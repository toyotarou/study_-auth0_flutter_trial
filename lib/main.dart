import 'package:auth0_flutter/auth0_flutter.dart';
import 'package:flutter/material.dart';

/// Auth0 のテナントのドメイン（Auth0 管理画面「設定」タブの「ドメイン」）
const String auth0Domain = 'dev-ny3pyp5wjffsmuph.us.auth0.com';

/// Auth0 に登録したアプリのクライアントID（Auth0 管理画面「設定」タブの「クライアントID」）
const String auth0ClientId = 'xgFInPZKvlDra7ECmLDT36swyNck7wEA';

/// ログイン後にアプリへ戻ってくるための合図の名前（build.gradle.kts の auth0Scheme と同じ値）
const String auth0CallbackScheme = 'auth0trial';

void main() {
  runApp(const Auth0TrialApp());
}

class Auth0TrialApp extends StatelessWidget {
  const Auth0TrialApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(title: 'Auth0 お試し', home: LoginPage());
  }
}

//////////////////////////////////////////////////

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final Auth0 auth0 = Auth0(auth0Domain, auth0ClientId);

  /// ログインに成功したときに Auth0 から受け取る通行証（トークン）一式。未ログインなら null
  Credentials? credentials;

  /// 画面に出すエラーメッセージ。エラーがなければ空文字
  String errorMessage = '';

  /// ログイン：Auth0 のログイン画面を開き、終わったら通行証を受け取る
  Future<void> login() async {
    try {
      final Credentials result = await auth0.webAuthentication(scheme: auth0CallbackScheme).login();
      setState(() {
        credentials = result;
        errorMessage = '';
      });
    } on WebAuthenticationException catch (e) {
      setState(() {
        errorMessage = 'ログイン失敗: ${e.code} / ${e.message}';
      });
    }
  }

  /// ログアウト：Auth0 側のログイン状態を消し、手元の通行証も捨てる
  Future<void> logout() async {
    try {
      await auth0.webAuthentication(scheme: auth0CallbackScheme).logout();
      setState(() {
        credentials = null;
        errorMessage = '';
      });
    } on WebAuthenticationException catch (e) {
      setState(() {
        errorMessage = 'ログアウト失敗: ${e.code} / ${e.message}';
      });
    }
  }

  ///
  @override
  Widget build(BuildContext context) {
    final bool isLoggedIn = credentials != null;

    return Scaffold(
      appBar: AppBar(title: const Text('Auth0 お試し')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(isLoggedIn ? 'ログイン中です' : 'ログインしていません', style: const TextStyle(fontSize: 20)),
              const SizedBox(height: 24),
              ElevatedButton(onPressed: isLoggedIn ? logout : login, child: Text(isLoggedIn ? 'ログアウト' : 'ログイン')),
              if (errorMessage.isNotEmpty) ...<Widget>[
                const SizedBox(height: 24),
                Text(errorMessage, style: const TextStyle(color: Colors.red)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
