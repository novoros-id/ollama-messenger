import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const LlmMessengerApp());
}

// --- Модели данных ---

class Message {
  final String role; // 'user' или 'assistant'
  final String content;
  final DateTime timestamp;

  Message({required this.role, required this.content, required this.timestamp});

  Map<String, dynamic> toJson() => {
    'role': role,
    'content': content,
    'timestamp': timestamp.toIso8601String(),
  };

  factory Message.fromJson(Map<String, dynamic> json) {
    return Message(
      role: json['role'],
      content: json['content'],
      timestamp: DateTime.parse(json['timestamp']),
    );
  }
}

// --- Основное приложение ---

class LlmMessengerApp extends StatelessWidget {
  const LlmMessengerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ollama Messenger',
      theme: ThemeData(
        primarySwatch: Colors.teal,
        useMaterial3: true,
        scaffoldBackgroundColor: Colors.grey[100],
      ),
      home: const ChatScreen(),
      debugShowCheckedModeBanner: false,
    );
  }
}

// --- Экран чата ---

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  List<Message> _messages = [];
  bool _isLoading = false;

  // Настройки по умолчанию (можно изменить в настройках)
  String _serverUrl = 'http://188.225.36.45/api/generate';
  String _model = 'gemma3:12b';
  String _username = 'ollamaadmin';
  String _password = ''; // Пароль лучше вводить через настройки

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  // Загрузка истории и настроек
  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();

    // Загрузка настроек
    setState(() {
      _serverUrl = prefs.getString('server_url') ?? _serverUrl;
      _model = prefs.getString('model_name') ?? _model;
      _username = prefs.getString('username') ?? _username;
      _password = prefs.getString('password') ?? '';
    });

    // Загрузка истории
    final historyJson = prefs.getStringList('chat_history') ?? [];
    setState(() {
      _messages = historyJson
          .map((e) => Message.fromJson(json.decode(e)))
          .toList();
    });

    _scrollToBottom();
  }

  // Сохранение истории
  Future<void> _saveHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final historyJson = _messages.map((m) => json.encode(m.toJson())).toList();
    await prefs.setStringList('chat_history', historyJson);
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // Отправка запроса
  Future<void> _sendMessage() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;

    // 1. Добавляем сообщение пользователя
    setState(() {
      _messages.add(Message(
        role: 'user',
        content: text,
        timestamp: DateTime.now(),
      ));
      _isLoading = true;
      _controller.clear();
    });
    _saveHistory();
    _scrollToBottom();

    try {
      // 2. Формируем полный промпт с историей (для контекста)
      // Ollama generate API простой, поэтому мы склеиваем историю в один большой промпт
      // Для более сложной работы лучше использовать API /api/chat, но здесь делаем через generate
      String fullPrompt = "";
      for (var msg in _messages) {
        if (msg.role == 'user') {
          fullPrompt += "User: ${msg.content}\n";
        } else {
          fullPrompt += "Assistant: ${msg.content}\n";
        }
      }
      fullPrompt += "Assistant: ";

      // 3. Отправляем запрос
      final authString = base64Encode(utf8.encode('$_username:$_password'));

      final response = await http.post(
        Uri.parse(_serverUrl),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Basic $authString',
        },
        body: json.encode({
          'model': _model,
          'prompt': fullPrompt,
          'stream': false, // Ждем полный ответ
        }),
      ).timeout(const Duration(seconds: 60)); // Таймаут 60 сек

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final aiResponse = data['response'] as String;

        setState(() {
          _messages.add(Message(
            role: 'assistant',
            content: aiResponse,
            timestamp: DateTime.now(),
          ));
          _isLoading = false;
        });
        _saveHistory();
        _scrollToBottom();
      } else {
        throw Exception('Ошибка сервера: ${response.statusCode}');
      }
    } catch (e) {
      setState(() {
        _isLoading = false;
        _messages.add(Message(
          role: 'assistant',
          content: '❌ Ошибка: $e\nПроверьте интернет, адрес сервера и пароль.',
          timestamp: DateTime.now(),
        ));
      });
      _saveHistory();
      _scrollToBottom();
    }
  }

  void _openSettings() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => SettingsScreen(
        initialUrl: _serverUrl,
        initialModel: _model,
        initialUser: _username,
        initialPass: _password,
      )),
    );

    if (result == true) {
      _loadData(); // Перезагружаем данные после сохранения настроек
      // Очищаем историю при смене модели/сервера? Решать вам. Пока оставляем.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ollama Chat'),
        backgroundColor: Colors.teal,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: _openSettings,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final confirm = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('Очистить историю?'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Нет')),
                    TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Да')),
                  ],
                ),
              );
              if (confirm == true) {
                setState(() => _messages.clear());
                _saveHistory();
              }
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Список сообщений
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.all(16),
              itemCount: _messages.length,
              itemBuilder: (context, index) {
                final msg = _messages[index];
                final isUser = msg.role == 'user';
                return Align(
                  alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isUser ? Colors.teal.shade100 : Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 4, offset: const Offset(0, 2))
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          msg.content,
                          style: const TextStyle(fontSize: 16),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${msg.timestamp.hour}:${msg.timestamp.minute.toString().padLeft(2, '0')}',
                          style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          // Индикатор загрузки
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  CircularProgressIndicator(strokeWidth: 2),
                  SizedBox(width: 10),
                  Text('Думаю...', style: TextStyle(color: Colors.grey)),
                ],
              ),
            ),

          // Поле ввода
          Container(
            padding: const EdgeInsets.all(8),
            color: Colors.white,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    decoration: InputDecoration(
                      hintText: 'Введите сообщение...',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                    ),
                    maxLines: null,
                    onSubmitted: (_) => _sendMessage(),
                  ),
                ),
                const SizedBox(width: 8),
                CircleAvatar(
                  backgroundColor: Colors.teal,
                  child: IconButton(
                    icon: const Icon(Icons.send, color: Colors.white),
                    onPressed: _isLoading ? null : _sendMessage,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// --- Экран настроек ---

class SettingsScreen extends StatefulWidget {
  final String initialUrl;
  final String initialModel;
  final String initialUser;
  final String initialPass;

  const SettingsScreen({
    super.key,
    required this.initialUrl,
    required this.initialModel,
    required this.initialUser,
    required this.initialPass,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late TextEditingController _urlController;
  late TextEditingController _modelController;
  late TextEditingController _userController;
  late TextEditingController _passController;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl);
    _modelController = TextEditingController(text: widget.initialModel);
    _userController = TextEditingController(text: widget.initialUser);
    _passController = TextEditingController(text: widget.initialPass);
  }

  @override
  void dispose() {
    _urlController.dispose();
    _modelController.dispose();
    _userController.dispose();
    _passController.dispose();
    super.dispose();
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('server_url', _urlController.text.trim());
    await prefs.setString('model_name', _modelController.text.trim());
    await prefs.setString('username', _userController.text.trim());
    await prefs.setString('password', _passController.text.trim());

    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки сервера')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextField(
              controller: _urlController,
              decoration: const InputDecoration(
                labelText: 'URL сервера (API)',
                hintText: 'http://.../api/generate',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _modelController,
              decoration: const InputDecoration(
                labelText: 'Модель',
                hintText: 'gemma3:12b',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _userController,
              decoration: const InputDecoration(
                labelText: 'Логин (Basic Auth)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _passController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Пароль',
                border: OutlineInputBorder(),
              ),
            ),
            const Spacer(),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: _saveSettings,
                child: const Text('Сохранить', style: TextStyle(fontSize: 18)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}