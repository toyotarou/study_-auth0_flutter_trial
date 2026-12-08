import 'dart:convert';

import 'package:auth0_flutter/auth0_flutter.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// Auth0 のテナントのドメイン（Auth0 管理画面「設定」タブの「ドメイン」）
const String auth0Domain = 'dev-ny3pyp5wjffsmuph.us.auth0.com';

/// Auth0 に登録したアプリのクライアントID（Auth0 管理画面「設定」タブの「クライアントID」）
const String auth0ClientId = 'xgFInPZKvlDra7ECmLDT36swyNck7wEA';

/// ログイン後にアプリへ戻ってくるための合図の名前（build.gradle.kts の auth0Scheme と同じ値）
const String auth0CallbackScheme = 'auth0trial';

/// Auth0 の Action（add_course_to_token）が通行証に足す項目の接頭辞（Action のコードと同じ値）
const String auth0ClaimNamespace = 'https://auth0-flutter-trial.example.com/';

/// 呼び出す API（205 の Laravel）を Auth0 に登録したときの識別子（Auth0 管理画面「API」の「識別子」と同じ値）
/// ログイン時にこれを渡すと、その API 用の通行証（アクセストークン）が JWT の形で発行される
const String auth0ApiAudience = 'https://auth0-flutter-trial-api.example.com';

/// 205 の Laravel（toyohide_laravel）の、通行証を確かめて中身を返す API
const String serverMeUrl = 'http://49.212.175.205:8081/api/auth0-trial/me';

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

  /// サーバ（205 の Laravel）から返ってきた内容。まだ呼んでいなければ空文字
  String serverResponseText = '';

  /// 画面に出すエラーメッセージ。エラーがなければ空文字
  String errorMessage = '';

  /// ログイン：Auth0 のログイン画面を開き、終わったら通行証を受け取る
  Future<void> login() async {
    try {
      final Credentials result = await auth0
          .webAuthentication(scheme: auth0CallbackScheme)
          .login(audience: auth0ApiAudience);
      // 確認用：通行証（ID トークン）の中身をすべてコンソールに出す
      // debugPrint('ID トークンの中身: ${const JsonEncoder.withIndent('  ').convert(readIdTokenPayload(result.idToken))}');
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
        serverResponseText = '';
        errorMessage = '';
      });
    } on WebAuthenticationException catch (e) {
      setState(() {
        errorMessage = 'ログアウト失敗: ${e.code} / ${e.message}';
      });
    }
  }

  /// サーバに確認：通行証（アクセストークン）を付けて 205 の Laravel を呼び、返ってきた中身を画面に出す
  Future<void> callServerMe() async {
    if (credentials == null) {
      return;
    }
    try {
      final http.Response response = await http.get(
        Uri.parse(serverMeUrl),
        headers: <String, String>{'Authorization': 'Bearer ${credentials!.accessToken}', 'Accept': 'application/json'},
      );
      final Object? decoded = jsonDecode(response.body);
      setState(() {
        serverResponseText = 'HTTP ${response.statusCode}\n${const JsonEncoder.withIndent('  ').convert(decoded)}';
      });
    } catch (e) {
      setState(() {
        serverResponseText = 'サーバ呼び出し失敗: $e';
      });
    }
  }

  /// 通行証（ID トークン）の中身を開いて、書かれている項目を取り出す
  /// ID トークンは「ヘッダー.中身.署名」の3つを . でつないだ文字列で、真ん中が中身（base64url の JSON）
  Map<String, dynamic> readIdTokenPayload(String idToken) {
    final List<String> parts = idToken.split('.');
    if (parts.length != 3) {
      return <String, dynamic>{};
    }
    final String payloadJson = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
    return jsonDecode(payloadJson) as Map<String, dynamic>;
  }

  /// 通行証に書かれたコース（standard / medium / premium）。書かれていなければ standard
  String readCourse(Map<String, dynamic> payload) {
    final Object? value = payload['${auth0ClaimNamespace}course'];
    return (value is String && value.isNotEmpty) ? value : 'standard';
  }

  /// 通行証に書かれたコースの有効期限（例 2027-01-31）。書かれていなければ null
  DateTime? readCourseExpiresAt(Map<String, dynamic> payload) {
    final Object? value = payload['${auth0ClaimNamespace}course_expires_at'];
    if (value is! String || value.isEmpty) {
      return null;
    }
    return DateTime.tryParse(value);
  }

  /// 通行証に書かれた役割（Auth0 のロール）の一覧。書かれていなければ空
  List<String> readRoles(Map<String, dynamic> payload) {
    final Object? value = payload['${auth0ClaimNamespace}roles'];
    if (value is! List) {
      return <String>[];
    }
    return value.whereType<String>().toList();
  }

  /// コースが使えるか（期限の日の終わりまで使える。期限なし・期限切れは使えない）
  bool isCourseAvailable(DateTime? courseExpiresAt) {
    if (courseExpiresAt == null) {
      return false;
    }
    final DateTime endOfExpireDay = DateTime(courseExpiresAt.year, courseExpiresAt.month, courseExpiresAt.day + 1);
    return DateTime.now().isBefore(endOfExpireDay);
  }

  /// コースごとに見せる中身（お試しなので文字だけ）
  String courseContentText(String course) {
    switch (course) {
      case 'premium':
        return 'premium の中身：AI予想が見られます';
      case 'medium':
        return 'medium の中身：候補馬が見られます';
      default:
        return 'standard の中身：レース一覧が見られます';
    }
  }

  ///
  @override
  Widget build(BuildContext context) {
    final bool isLoggedIn = credentials != null;

    final Map<String, dynamic> idTokenPayload = isLoggedIn
        ? readIdTokenPayload(credentials!.idToken)
        : <String, dynamic>{};
    final String course = readCourse(idTokenPayload);
    final DateTime? courseExpiresAt = readCourseExpiresAt(idTokenPayload);
    final List<String> roles = readRoles(idTokenPayload);
    final bool isAdmin = roles.contains('admin');

    return Scaffold(
      appBar: AppBar(title: const Text('Auth0 お試し')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(isLoggedIn ? 'ログイン中です' : 'ログインしていません', style: const TextStyle(fontSize: 20)),
              // ログインした人の情報（通行証の中の ID トークンから取り出したもの）
              if (credentials != null) ...<Widget>[
                const SizedBox(height: 16),
                Text('名前: ${credentials!.user.name ?? '(なし)'}'),
                Text('メール: ${credentials!.user.email ?? '(なし)'}'),
                Text('利用者ID: ${credentials!.user.sub}'),
                Text('通行証の期限: ${credentials!.expiresAt.toLocal()}'),
                // コースと期限（Action が通行証に書き込んだもの）による出し分け
                const SizedBox(height: 16),
                Text('コース: $course'),
                Text(
                  'コースの期限: ${courseExpiresAt == null ? '(なし)' : '${courseExpiresAt.year}-${courseExpiresAt.month.toString().padLeft(2, '0')}-${courseExpiresAt.day.toString().padLeft(2, '0')}'}',
                ),
                const SizedBox(height: 8),
                Text(
                  isCourseAvailable(courseExpiresAt) ? courseContentText(course) : '期限が切れています。事務局へご連絡ください',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                // 役割（Auth0 のロール）による出し分け
                const SizedBox(height: 16),
                Text('役割: ${roles.isEmpty ? '(なし)' : roles.join(', ')}'),
                if (isAdmin)
                  const Text(
                    '管理者メニュー（ステップ11で作ります）',
                    style: TextStyle(color: Colors.blue, fontWeight: FontWeight.bold),
                  ),
                // サーバ（205 の Laravel）に通行証を見せて、中身を確かめてもらう
                const SizedBox(height: 16),
                ElevatedButton(onPressed: callServerMe, child: const Text('サーバに確認')),
                if (serverResponseText.isNotEmpty) Text(serverResponseText),
              ],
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
