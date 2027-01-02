import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api/abs_client.dart';
import '../app.dart';
import 'theme.dart';
import 'web_links.dart';
import 'widgets.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, this.again = false});

  /// Signing in again to the account already open.
  final bool again;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _server = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _show = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.again) {
      final a = context.read<AppModel>().session?.client.account;
      _server.text = a?.server ?? '';
      _user.text = a?.username ?? '';
    }
  }

  @override
  void dispose() {
    _server.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final model = context.read<AppModel>();
    if (_server.text.trim().isEmpty || _user.text.trim().isEmpty) {
      setState(() => _error = 'Fill in the server address and username.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final server = await AbsClient.findServer(_server.text);
      final account = await AbsClient.login(
        server,
        _user.text.trim(),
        _password.text,
      );
      await model.signIn(account);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = messageOf(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: widget.again ? AppBar(backgroundColor: AppColors.ground) : null,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(gutter + 4),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.headphones_rounded,
                      size: 44,
                      color: AppColors.accent,
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Connect to Audiobookshelf',
                      style: text.headlineLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Use the same address and sign-in as in your browser.',
                      style: text.bodyLarge?.copyWith(color: AppColors.muted),
                    ),
                    const SizedBox(height: 28),
                    TextField(
                      controller: _server,
                      readOnly: widget.again,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Server address',
                        hintText: 'books.example.com',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _user,
                      autocorrect: false,
                      autofillHints: const [AutofillHints.username],
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(labelText: 'Username'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _password,
                      obscureText: !_show,
                      autofillHints: const [AutofillHints.password],
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        suffixIcon: IconButton(
                          tooltip: _show ? 'Hide password' : 'Show password',
                          onPressed: () => setState(() => _show = !_show),
                          icon: Icon(
                            _show
                                ? Icons.visibility_off_rounded
                                : Icons.visibility_rounded,
                          ),
                        ),
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _error!,
                          style: text.bodyMedium?.copyWith(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: Text(_busy ? 'Connecting' : 'Sign in'),
                    ),
                    const SizedBox(height: 8),
                    Center(
                      child: TextButton(
                        onPressed: () => openWebPage(context, privacyPage),
                        child: const Text('Privacy policy'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
