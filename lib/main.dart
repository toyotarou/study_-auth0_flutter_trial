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

/// 205 の Laravel（toyohide_laravel）の、【管理者だけ】利用者一覧の API（コース変更は、この後ろに /{利用者ID}/course を付ける）
const String serverUsersUrl = 'http://49.212.175.205:8081/api/auth0-trial/users';

/// 選べるコース
const List<String> courseList = <String>['standard', 'medium', 'premium'];

/// 205 の Laravel（toyohide_laravel）の、【管理者だけ】会員番号を発行する API
const String serverMemberNumbersUrl = 'http://49.212.175.205:8081/api/auth0-trial/member-numbers';

/// 会員番号の人（メールアドレスなし）の入れ物（Auth0 のデータベース接続の名前）
const String memberNumberConnection = 'member-number-users';

/// 205 の Laravel（toyohide_laravel）の、自分のパスワードを変える API
const String serverMyPasswordUrl = 'http://49.212.175.205:8081/api/auth0-trial/me/password';

/// 会員番号の人の初期パスワード（新しいパスワードには使えない。馬眼力と同じ）
const String memberInitialPassword = '0000';

/// 新しいパスワードの最低の文字数（馬眼力と同じ）
const int newPasswordMinLength = 4;

/// 205 の Laravel（toyohide_laravel）の、【ログイン不要】会員番号の人の「パスワードを戻してほしい」お願いを受け付ける API
const String serverPasswordResetRequestsUrl = 'http://49.212.175.205:8081/api/auth0-trial/password-reset-requests';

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

  /// 通行証を更新するための券（リフレッシュトークン）。ログインしていなければ null
  /// 更新のときに新しい券が返ってこないこともあるので、通行証とは別に取っておく
  String? savedRefreshToken;

  /// サーバ（205 の Laravel）から返ってきた内容。まだ呼んでいなければ空文字
  String serverResponseText = '';

  /// 画面に出すエラーメッセージ。エラーがなければ空文字
  String errorMessage = '';

  /// 起動直後に、端末に保存された通行証を確かめている最中か
  bool isCheckingSavedCredentials = true;

  /// パスワード変更の画面：新しいパスワードの入力欄
  final TextEditingController newPasswordController = TextEditingController();

  /// パスワード変更の画面：確認用（もう一度）の入力欄
  final TextEditingController confirmPasswordController = TextEditingController();

  /// パスワード変更を送信している最中か
  bool isSendingPassword = false;

  /// パスワード変更の画面に出すメッセージ。なければ空文字
  String passwordMessage = '';

  /// 【管理者だけ】「パスワードを戻してほしい」お願いの件数（ホームの「利用者一覧」ボタンに赤で出す）
  int passwordResetRequestCount = 0;

  /// 「パスワードを戻してほしい」ダイアログの会員番号の入力欄
  /// ダイアログを閉じる動きの途中でも入力欄が使っているので、ダイアログごとに作って捨てず、画面全体で1つ持つ
  final TextEditingController resetRequestMemberNumberController = TextEditingController();

  @override
  void initState() {
    super.initState();
    restoreSavedCredentials();
  }

  @override
  void dispose() {
    newPasswordController.dispose();
    confirmPasswordController.dispose();
    resetRequestMemberNumberController.dispose();
    super.dispose();
  }

  /// パスワードを変える（初期パスワード 0000 のままの人）
  /// 入力を確かめてから 205 の Laravel に送り、成功したら通行証を取り替える
  /// （取り替えのときに Action が動き、「変更が必要」の印のない通行証になるので、そのままホーム画面に切り替わる）
  Future<void> changeMyPassword() async {
    final String newPassword = newPasswordController.text.trim();
    final String confirmPassword = confirmPasswordController.text.trim();

    // 馬眼力のパスワード変更画面と同じ決まり
    if (newPassword.length < newPasswordMinLength) {
      setState(() => passwordMessage = '$newPasswordMinLength文字以上にしてください。');
      return;
    }
    if (newPassword == memberInitialPassword) {
      setState(() => passwordMessage = '「$memberInitialPassword」は使えません。');
      return;
    }
    if (newPassword != confirmPassword) {
      setState(() => passwordMessage = '確認用のパスワードが一致しません。');
      return;
    }

    setState(() {
      isSendingPassword = true;
      passwordMessage = '';
    });

    final Credentials? usable = await getUsableCredentials();
    if (usable == null) {
      setState(() => isSendingPassword = false);
      return;
    }

    try {
      final http.Response response = await http.post(
        Uri.parse(serverMyPasswordUrl),
        headers: <String, String>{
          'Authorization': 'Bearer ${usable.accessToken}',
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(<String, String>{'new_password': newPassword}),
      );
      final Map<String, dynamic> decoded = jsonDecode(response.body) as Map<String, dynamic>;
      if (!mounted) {
        return;
      }
      if (response.statusCode == 200 && decoded['result'] == 'ok') {
        newPasswordController.clear();
        confirmPasswordController.clear();
        setState(() => passwordMessage = '');
        // 通行証を取り替える（印のない通行証になれば、ホーム画面に切り替わる）
        await refreshCredentials();
      } else {
        setState(() => passwordMessage = '変えられませんでした: HTTP ${response.statusCode} / ${decoded['message'] ?? ''}');
      }
    } catch (e) {
      if (mounted) {
        setState(() => passwordMessage = '通信に失敗しました: $e');
      }
    } finally {
      if (mounted) {
        setState(() => isSendingPassword = false);
      }
    }
  }

  /// 起動したとき：端末の安全な保存場所（credentialsManager）に通行証が残っていれば取り出して、ログイン中にする
  /// 通行証の期限が切れていても、保存係が更新用の券（リフレッシュトークン）で自動で取り替えてくれる
  Future<void> restoreSavedCredentials() async {
    try {
      final bool hasSavedCredentials = await auth0.credentialsManager.hasValidCredentials();
      if (hasSavedCredentials) {
        final Credentials saved = await auth0.credentialsManager.credentials();
        if (!mounted) {
          return;
        }
        setState(() {
          credentials = saved;
          savedRefreshToken = saved.refreshToken;
        });
        // 管理者なら、お願いの件数を読む
        await loadPasswordResetRequestCount();
      }
    } on CredentialsManagerException catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        errorMessage = '保存された通行証を読めませんでした。ログインし直してください: ${e.code} / ${e.message}';
      });
    } finally {
      if (mounted) {
        setState(() {
          isCheckingSavedCredentials = false;
        });
      }
    }
  }

  /// サーバを呼ぶ前に、保存係から使える通行証をもらう（期限切れなら保存係が自動で取り替える）
  /// 取り替わっていれば画面の通行証も入れ替える。もらえなければ null
  Future<Credentials?> getUsableCredentials() async {
    try {
      final Credentials current = await auth0.credentialsManager.credentials();
      if (mounted) {
        setState(() {
          credentials = current;
          savedRefreshToken = current.refreshToken ?? savedRefreshToken;
        });
      }
      return current;
    } on CredentialsManagerException catch (e) {
      if (mounted) {
        setState(() {
          errorMessage = '通行証を取り出せませんでした。ログインし直してください: ${e.code} / ${e.message}';
        });
      }
      return null;
    }
  }

  /// ログイン：Auth0 のログイン画面を開き、終わったら通行証を受け取る
  /// connection を渡すと、その接続（例 member-number-users）のログイン画面で開く。渡さなければメールの人の接続
  Future<void> login({String? connection}) async {
    try {
      final Credentials result = await auth0
          .webAuthentication(scheme: auth0CallbackScheme)
          .login(
            audience: auth0ApiAudience,
            // offline_access：通行証を更新するための券（リフレッシュトークン）も一緒にもらう
            scopes: <String>{'openid', 'profile', 'email', 'offline_access'},
            parameters: <String, String>{
              // 毎回ログイン画面を出す（前の人のログインの記録で、自動でログインし直さない）
              'prompt': 'login',
              'connection': ?connection,
            },
          );
      // 確認用：通行証（ID トークン）の中身をすべてコンソールに出す
      // debugPrint('ID トークンの中身: ${const JsonEncoder.withIndent('  ').convert(readIdTokenPayload(result.idToken))}');
      setState(() {
        credentials = result;
        savedRefreshToken = result.refreshToken;
        errorMessage = '';
      });
      // 管理者なら、お願いの件数を読む
      await loadPasswordResetRequestCount();
    } on WebAuthenticationException catch (e) {
      setState(() {
        errorMessage = 'ログイン失敗: ${e.code} / ${e.message}';
      });
    }
  }

  /// 【管理者だけ】「パスワードを戻してほしい」お願いの件数を読む（利用者一覧の中で、お願いの日時がある人を数える）
  /// 管理者でない人・パスワード変更前の人は読まない。読めなかったときは今の件数のまま
  Future<void> loadPasswordResetRequestCount() async {
    if (credentials == null) {
      return;
    }
    final Map<String, dynamic> payload = readIdTokenPayload(credentials!.idToken);
    if (!readRoles(payload).contains('admin') || readMustChangePassword(payload)) {
      return;
    }
    final Credentials? usable = await getUsableCredentials();
    if (usable == null) {
      return;
    }
    try {
      final http.Response response = await http.get(
        Uri.parse(serverUsersUrl),
        headers: <String, String>{'Authorization': 'Bearer ${usable.accessToken}', 'Accept': 'application/json'},
      );
      final Map<String, dynamic> decoded = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode != 200 || decoded['result'] != 'ok') {
        return;
      }
      final List<dynamic> rawUserList = (decoded['users'] as List<dynamic>?) ?? <dynamic>[];
      final int count = rawUserList
          .whereType<Map<String, dynamic>>()
          .where((Map<String, dynamic> user) => user['password_reset_requested_at'] != null)
          .length;
      if (mounted) {
        setState(() => passwordResetRequestCount = count);
      }
    } catch (_) {
      // 件数は目安なので、読めなくても何もしない
    }
  }

  /// 【ログイン不要】会員番号の人の「パスワードを戻してほしい」お願いのダイアログを開く（外をタップすれば閉じる）
  /// 番号が実在するかどうかに関係なく、いつも同じ返事を出す（馬眼力と同じ）
  Future<void> openPasswordResetRequestDialog() async {
    // final TextEditingController memberNumberController = TextEditingController();   // 旧：ダイアログごとに作っていた（閉じた直後に捨てて赤い画面になった）
    final TextEditingController memberNumberController = resetRequestMemberNumberController;
    memberNumberController.clear();
    String dialogMessage = '';
    bool isSending = false;

    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialogState) {
            return AlertDialog(
              title: const Text('パスワードを戻してほしい'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('会員番号を入れて「送信」を押してください。管理者が確認して、パスワードを「0000」に戻します。'),
                  const SizedBox(height: 16),
                  TextField(
                    controller: memberNumberController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '会員番号（8桁）'),
                  ),
                  if (dialogMessage.isNotEmpty) ...<Widget>[const SizedBox(height: 16), Text(dialogMessage)],
                ],
              ),
              actions: <Widget>[
                ElevatedButton(
                  onPressed: isSending
                      ? null
                      : () async {
                          final String memberNumber = memberNumberController.text.trim();
                          if (memberNumber.isEmpty) {
                            setDialogState(() => dialogMessage = '会員番号を入れてください。');
                            return;
                          }
                          setDialogState(() {
                            isSending = true;
                            dialogMessage = '';
                          });
                          String resultMessage;
                          try {
                            final http.Response response = await http.post(
                              Uri.parse(serverPasswordResetRequestsUrl),
                              headers: <String, String>{
                                'Accept': 'application/json',
                                'Content-Type': 'application/json',
                              },
                              body: jsonEncode(<String, String>{'username': memberNumber}),
                            );
                            if (response.statusCode == 200) {
                              resultMessage = '受け付けました。管理者が確認して、パスワードを「0000」に戻します。戻ったら、「0000」でログインして新しいパスワードを決めてください。';
                            } else if (response.statusCode == 429) {
                              resultMessage = '回数が多すぎます。1分ほど待ってから、もう一度お試しください。';
                            } else {
                              resultMessage = '送れませんでした（HTTP ${response.statusCode}）。もう一度お試しください。';
                            }
                          } catch (e) {
                            resultMessage = '通信に失敗しました: $e';
                          }
                          if (!dialogContext.mounted) {
                            return;
                          }
                          setDialogState(() {
                            isSending = false;
                            dialogMessage = resultMessage;
                          });
                        },
                  child: const Text('送信'),
                ),
              ],
            );
          },
        );
      },
    );
    // memberNumberController.dispose();   // 旧：閉じる動きの途中で捨ててしまい、赤い画面になった。捨てるのは画面の dispose で行う
  }

  /// ログアウト：Auth0 側のログイン状態を消し、手元の通行証も捨てる
  Future<void> logout() async {
    try {
      await auth0.webAuthentication(scheme: auth0CallbackScheme).logout();
      setState(() {
        credentials = null;
        savedRefreshToken = null;
        passwordResetRequestCount = 0;
        serverResponseText = '';
        errorMessage = '';
      });
    } on WebAuthenticationException catch (e) {
      setState(() {
        errorMessage = 'ログアウト失敗: ${e.code} / ${e.message}';
      });
    }
  }

  /// 通行証を更新：取っておいた券（リフレッシュトークン）を Auth0 に見せて、新しい通行証に取り替える
  /// 更新のときにも Action（add_course_to_token）が動くので、書き換えた後のコース・期限・役割が入る
  Future<void> refreshCredentials() async {
    final String? refreshToken = savedRefreshToken;
    if (credentials == null || refreshToken == null) {
      setState(() {
        errorMessage = '通行証を更新するための券がありません。ログインし直してください';
      });
      return;
    }
    try {
      final Credentials result = await auth0.api.renewCredentials(refreshToken: refreshToken);

      // 取り替えた通行証を、端末の保存場所にも書き戻す（書き戻さないと、アプリを閉じたときに古い通行証に戻ってしまう）
      // 新しい券が返ってこなかったときは、今の券を付けて保存する（券を失うと、次に起動したときに自動で更新できなくなる）
      final Credentials toStore = (result.refreshToken != null)
          ? result
          : Credentials(
              idToken: result.idToken,
              accessToken: result.accessToken,
              refreshToken: refreshToken,
              expiresAt: result.expiresAt,
              scopes: result.scopes,
              user: result.user,
              tokenType: result.tokenType,
            );

      await auth0.credentialsManager.storeCredentials(toStore);

      if (!mounted) {
        return;
      }
      setState(() {
        credentials = toStore;
        // 新しい券が返ってきたときだけ取り替える（返ってこなければ今の券を使い続ける）
        savedRefreshToken = toStore.refreshToken;
        serverResponseText = '';
        errorMessage = '';
      });
    } on ApiException catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        errorMessage = '通行証の更新に失敗: ${e.statusCode} / ${e.message}';
      });
    } on CredentialsManagerException catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        errorMessage = '通行証の保存に失敗: ${e.code} / ${e.message}';
      });
    }
  }

  /// サーバに確認：通行証（アクセストークン）を付けて 205 の Laravel を呼び、返ってきた中身を画面に出す
  Future<void> callServerMe() async {
    if (credentials == null) {
      return;
    }
    // 保存係から使える通行証をもらう（期限切れの通行証でサーバに断られないようにする）
    final Credentials? usable = await getUsableCredentials();
    if (usable == null) {
      return;
    }
    try {
      final http.Response response = await http.get(
        Uri.parse(serverMeUrl),
        headers: <String, String>{'Authorization': 'Bearer ${usable.accessToken}', 'Accept': 'application/json'},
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

  /// 通行証に「パスワードの変更が必要」の印があるか（初期パスワード 0000 のままの人）
  bool readMustChangePassword(Map<String, dynamic> payload) {
    return payload['${auth0ClaimNamespace}must_change_password'] == true;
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
    // 起動直後、保存された通行証を確かめている間は、くるくる回る表示だけを出す
    if (isCheckingSavedCredentials) {
      return Scaffold(
        appBar: AppBar(title: const Text('Auth0 お試し')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final bool isLoggedIn = credentials != null;

    final Map<String, dynamic> idTokenPayload = isLoggedIn
        ? readIdTokenPayload(credentials!.idToken)
        : <String, dynamic>{};
    final String course = readCourse(idTokenPayload);
    final DateTime? courseExpiresAt = readCourseExpiresAt(idTokenPayload);
    final List<String> roles = readRoles(idTokenPayload);
    final bool isAdmin = roles.contains('admin');

    // 初期パスワード（0000）のままの人には、ホーム画面の代わりにパスワード変更の画面だけを出す（馬眼力と同じ）
    if (isLoggedIn && readMustChangePassword(idTokenPayload)) {
      return Scaffold(
        appBar: AppBar(title: const Text('パスワードの変更')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Text('初期パスワードのままです。新しいパスワードを決めてください。', style: TextStyle(fontSize: 16)),
              const SizedBox(height: 8),
              const Text('（$newPasswordMinLength文字以上。「$memberInitialPassword」は使えません）'),
              const SizedBox(height: 24),
              TextField(
                controller: newPasswordController,
                obscureText: true,
                decoration: const InputDecoration(labelText: '新しいパスワード'),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: confirmPasswordController,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'もう一度'),
              ),
              const SizedBox(height: 24),
              ElevatedButton(onPressed: isSendingPassword ? null : changeMyPassword, child: const Text('送信')),
              if (passwordMessage.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                Text(passwordMessage, style: const TextStyle(color: Colors.red)),
              ],
              if (errorMessage.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                Text(errorMessage, style: const TextStyle(color: Colors.red)),
              ],
              const SizedBox(height: 32),
              OutlinedButton(onPressed: isSendingPassword ? null : logout, child: const Text('ログアウト')),
            ],
          ),
        ),
      );
    }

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
                // if (isAdmin)
                //   const Text(
                //     '管理者メニュー（ステップ11で作ります）',
                //     style: TextStyle(color: Colors.blue, fontWeight: FontWeight.bold),
                //   ),
                // 管理者メニュー：利用者一覧（コースと期限の変更）を開く
                if (isAdmin)
                  ElevatedButton(
                    onPressed: () async {
                      // 保存係から使える通行証をもらってから開く（期限切れの通行証でサーバに断られないようにする）
                      final Credentials? usable = await getUsableCredentials();
                      if (usable == null || !context.mounted) {
                        return;
                      }
                      Navigator.of(context)
                          .push(
                            MaterialPageRoute<void>(
                              builder: (BuildContext context) => UserManagementPage(accessToken: usable.accessToken),
                            ),
                          )
                          // 利用者一覧から戻ってきたら通行証を更新する（自分のコースを変えたときに、ホーム画面へすぐ反映させるため）
                          // .then((_) => refreshCredentials());   // 旧（ステップ11-4）
                          // あわせて、お願いの件数も読み直す（0000に戻したら減る）
                          .then((_) async {
                            await refreshCredentials();
                            await loadPasswordResetRequestCount();
                          });
                    },
                    // child: const Text('利用者一覧'),   // 旧（ステップ11-3）
                    // 「パスワードを戻してほしい」お願いがあれば、件数を赤で出す（馬眼力の管理メニューの赤い印）
                    child: Text(
                      passwordResetRequestCount > 0 ? '利用者一覧（お願い $passwordResetRequestCount件）' : '利用者一覧',
                      style: passwordResetRequestCount > 0 ? const TextStyle(color: Colors.red) : null,
                    ),
                  ),
                // 通行証を更新する（他の管理者にコースを変えてもらったときなどに、ログアウトせずに反映させる）
                const SizedBox(height: 16),
                ElevatedButton(onPressed: refreshCredentials, child: const Text('通行証を更新')),
                // サーバ（205 の Laravel）に通行証を見せて、中身を確かめてもらう
                const SizedBox(height: 16),
                ElevatedButton(onPressed: callServerMe, child: const Text('サーバに確認')),
                if (serverResponseText.isNotEmpty) Text(serverResponseText),
              ],
              const SizedBox(height: 24),
              ElevatedButton(onPressed: isLoggedIn ? logout : login, child: Text(isLoggedIn ? 'ログアウト' : 'ログイン')),
              // 会員番号の人（メールアドレスなし）は、会員番号用の接続のログイン画面で開く
              if (!isLoggedIn) ...<Widget>[
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () => login(connection: memberNumberConnection),
                  child: const Text('会員番号でログイン'),
                ),
                const SizedBox(height: 8),
                TextButton(onPressed: openPasswordResetRequestDialog, child: const Text('会員番号の方：パスワードを戻してほしい')),
              ],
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

//////////////////////////////////////////////////

/// 日付を 2027-01-31 の形の文字列にする
String formatDate(DateTime date) {
  return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}

/// 利用者一覧の1人分（205 の Laravel の /api/auth0-trial/users が返す形）
class TrialUser {
  TrialUser({
    required this.userId,
    required this.email,
    required this.course,
    required this.courseExpiresAt,
    this.username,
    this.passwordResetRequestedAt,
  });

  factory TrialUser.fromJson(Map<String, dynamic> json) {
    return TrialUser(
      userId: (json['user_id'] ?? '').toString(),
      email: (json['email'] ?? '').toString(),
      username: json['username']?.toString(),
      passwordResetRequestedAt: json['password_reset_requested_at']?.toString(),
      course: json['course']?.toString(),
      courseExpiresAt: json['course_expires_at']?.toString(),
    );
  }

  /// Auth0 の利用者ID（例 auth0|6b1743a2150efedd5e849e71）
  final String userId;

  /// メールアドレス（会員番号の人は空文字）
  final String email;

  /// 会員番号（Auth0 のユーザー名）。メールの人は null
  final String? username;

  /// 「パスワードを戻してほしい」お願いの日時。お願いがなければ null（管理者が0000に戻すと消える）
  final String? passwordResetRequestedAt;

  /// 一覧などに出す名前：メールアドレスがあればメールアドレス、なければ会員番号
  String get displayName => email.isNotEmpty ? email : '会員番号: ${username ?? '(なし)'}';

  /// コース（standard / medium / premium）。書かれていなければ null
  final String? course;

  /// コースの期限（例 2027-01-31）。書かれていなければ null
  final String? courseExpiresAt;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'user_id': userId,
      'email': email,
      'username': username,
      'password_reset_requested_at': passwordResetRequestedAt,
      'course': course,
      'course_expires_at': courseExpiresAt,
    };
  }
}

//////////////////////////////////////////////////

/// 【管理者だけ】利用者一覧。行を押すと、コースと期限を変えるダイアログが開く
class UserManagementPage extends StatefulWidget {
  const UserManagementPage({super.key, required this.accessToken});

  /// サーバに見せる通行証（アクセストークン）
  final String accessToken;

  @override
  State<UserManagementPage> createState() => _UserManagementPageState();
}

class _UserManagementPageState extends State<UserManagementPage> {
  /// 一覧を読み込み中か
  bool isLoading = true;

  /// 画面に出すエラーメッセージ。エラーがなければ空文字
  String errorMessage = '';

  /// 利用者の一覧
  List<TrialUser> userList = <TrialUser>[];

  @override
  void initState() {
    super.initState();
    loadUserList();
  }

  /// 205 の Laravel から利用者の一覧を読み込む
  Future<void> loadUserList() async {
    setState(() {
      isLoading = true;
      errorMessage = '';
    });
    try {
      final http.Response response = await http.get(
        Uri.parse(serverUsersUrl),
        headers: <String, String>{'Authorization': 'Bearer ${widget.accessToken}', 'Accept': 'application/json'},
      );
      final Map<String, dynamic> decoded = jsonDecode(response.body) as Map<String, dynamic>;
      if (!mounted) {
        return;
      }
      if (response.statusCode == 200 && decoded['result'] == 'ok') {
        final List<dynamic> rawUserList = (decoded['users'] as List<dynamic>?) ?? <dynamic>[];
        setState(() {
          userList = rawUserList.whereType<Map<String, dynamic>>().map(TrialUser.fromJson).toList();
          isLoading = false;
        });
      } else {
        setState(() {
          errorMessage = 'HTTP ${response.statusCode} / ${decoded['message'] ?? ''}';
          isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        errorMessage = '一覧の読み込みに失敗しました: $e';
        isLoading = false;
      });
    }
  }

  /// 205 の Laravel に、コースと期限の書き換えを頼む。うまくいけば空文字、だめならエラーメッセージを返す
  Future<String> updateCourse(TrialUser user, String course, DateTime? courseExpiresAt) async {
    try {
      final http.Response response = await http.patch(
        Uri.parse('$serverUsersUrl/${Uri.encodeComponent(user.userId)}/course'),
        headers: <String, String>{
          'Authorization': 'Bearer ${widget.accessToken}',
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(<String, dynamic>{
          'course': course,
          'course_expires_at': courseExpiresAt == null ? null : formatDate(courseExpiresAt),
        }),
      );
      final Map<String, dynamic> decoded = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && decoded['result'] == 'ok') {
        return '';
      }
      return 'HTTP ${response.statusCode} / ${decoded['message'] ?? ''}';
    } catch (e) {
      return '送信に失敗しました: $e';
    }
  }

  /// 【管理者だけ】会員番号の人のパスワードを 0000 に戻すよう、205 の Laravel に頼む。うまくいけば空文字、だめならエラーメッセージを返す
  Future<String> resetMemberPassword(TrialUser user) async {
    try {
      final http.Response response = await http.post(
        Uri.parse('$serverUsersUrl/${Uri.encodeComponent(user.userId)}/password-reset'),
        headers: <String, String>{'Authorization': 'Bearer ${widget.accessToken}', 'Accept': 'application/json'},
      );
      final Map<String, dynamic> decoded = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && decoded['result'] == 'ok') {
        return '';
      }
      return 'HTTP ${response.statusCode} / ${decoded['message'] ?? ''}';
    } catch (e) {
      return '送信に失敗しました: $e';
    }
  }

  /// コースと期限を変えるダイアログを開く（外をタップすれば閉じる）
  Future<void> openCourseDialog(TrialUser user) async {
    String selectedCourse = courseList.contains(user.course) ? user.course! : 'standard';
    DateTime? selectedExpiresAt = user.courseExpiresAt == null ? null : DateTime.tryParse(user.courseExpiresAt!);
    String dialogErrorMessage = '';
    bool isSending = false;

    /// 0000に戻したときの知らせ。なければ空文字
    String dialogInfoMessage = '';

    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialogState) {
            return AlertDialog(
              title: Text(user.displayName),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('コース'),
                  DropdownButton<String>(
                    value: selectedCourse,
                    isExpanded: true,
                    items: courseList
                        .map((String course) => DropdownMenuItem<String>(value: course, child: Text(course)))
                        .toList(),
                    onChanged: (String? value) {
                      if (value != null) {
                        setDialogState(() => selectedCourse = value);
                      }
                    },
                  ),
                  const SizedBox(height: 16),
                  const Text('期限'),
                  Text(selectedExpiresAt == null ? '(なし)' : formatDate(selectedExpiresAt!)),
                  Wrap(
                    children: <Widget>[
                      TextButton(
                        onPressed: () async {
                          final DateTime? picked = await showDatePicker(
                            context: context,
                            initialDate: selectedExpiresAt ?? DateTime.now(),
                            firstDate: DateTime(2020),
                            lastDate: DateTime(2100),
                          );
                          if (picked != null) {
                            setDialogState(() => selectedExpiresAt = picked);
                          }
                        },
                        child: const Text('日付を選択'),
                      ),
                      TextButton(
                        onPressed: () => setDialogState(() => selectedExpiresAt = null),
                        child: const Text('期限なし'),
                      ),
                    ],
                  ),
                  // 会員番号の人（メールアドレスなし）だけ：パスワードを0000に戻す
                  if (user.email.isEmpty) ...<Widget>[
                    const SizedBox(height: 16),
                    if (user.passwordResetRequestedAt != null)
                      const Text('パスワードを戻してほしいお願いがあります', style: TextStyle(color: Colors.red)),
                    OutlinedButton(
                      onPressed: isSending
                          ? null
                          : () async {
                              setDialogState(() {
                                isSending = true;
                                dialogErrorMessage = '';
                                dialogInfoMessage = '';
                              });
                              final String resultMessage = await resetMemberPassword(user);
                              if (!dialogContext.mounted) {
                                return;
                              }
                              if (resultMessage.isEmpty) {
                                // お願いが片付いたので、その行の赤い印をすぐに消す
                                replaceUserInList(
                                  TrialUser(
                                    userId: user.userId,
                                    email: user.email,
                                    username: user.username,
                                    course: user.course,
                                    courseExpiresAt: user.courseExpiresAt,
                                  ),
                                );
                                setDialogState(() {
                                  isSending = false;
                                  dialogInfoMessage = '「0000」に戻しました。7日以内に、新しいパスワードに変えてもらってください。';
                                });
                              } else {
                                setDialogState(() {
                                  isSending = false;
                                  dialogErrorMessage = resultMessage;
                                });
                              }
                            },
                      child: const Text('パスワードを0000に戻す'),
                    ),
                  ],
                  if (dialogInfoMessage.isNotEmpty) Text(dialogInfoMessage),
                  if (dialogErrorMessage.isNotEmpty)
                    Text(dialogErrorMessage, style: const TextStyle(color: Colors.red)),
                ],
              ),
              actions: <Widget>[
                ElevatedButton(
                  onPressed: isSending
                      ? null
                      : () async {
                          setDialogState(() {
                            isSending = true;
                            dialogErrorMessage = '';
                          });
                          final String resultMessage = await updateCourse(user, selectedCourse, selectedExpiresAt);
                          if (!dialogContext.mounted) {
                            return;
                          }
                          if (resultMessage.isEmpty) {
                            // 書き換えに成功したら、その行の表示をすぐに置き換える
                            // （Auth0 の一覧は反映が数秒遅れるので、ここで読み直すと古い値が返ってくることがある）
                            replaceUserInList(
                              TrialUser(
                                userId: user.userId,
                                email: user.email,
                                username: user.username,
                                passwordResetRequestedAt: user.passwordResetRequestedAt,
                                course: selectedCourse,
                                courseExpiresAt: selectedExpiresAt == null ? null : formatDate(selectedExpiresAt!),
                              ),
                            );
                            Navigator.of(dialogContext).pop();
                          } else {
                            setDialogState(() {
                              isSending = false;
                              dialogErrorMessage = resultMessage;
                            });
                          }
                        },
                  child: const Text('送信'),
                ),
              ],
            );
          },
        );
      },
    );

    // // ダイアログを閉じたら一覧を読み直す（書き換えた結果を表示するため）
    // // → Auth0 の一覧は反映が数秒遅れて古い値が返ってくるので、送信成功時に replaceUserInList で置き換える形に変えた
    // if (mounted) {
    //   await loadUserList();
    // }
  }

  /// 【管理者だけ】会員番号を発行する：205 の Laravel に頼み、発行できたら番号と初期パスワードをダイアログで見せる
  Future<void> issueMemberNumber() async {
    String message;
    try {
      final http.Response response = await http.post(
        Uri.parse(serverMemberNumbersUrl),
        headers: <String, String>{'Authorization': 'Bearer ${widget.accessToken}', 'Accept': 'application/json'},
      );
      final Map<String, dynamic> decoded = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && decoded['result'] == 'ok') {
        final String memberNumber = (decoded['username'] ?? '').toString();
        message = '会員番号：$memberNumber\n初期パスワード：0000\n\nこの番号とパスワードを、会員の方にお伝えください。';
        // 一覧にすぐ足す（Auth0 の一覧は反映が数秒遅れるので、読み直しは待たない）
        if (mounted) {
          setState(() {
            userList = <TrialUser>[
              TrialUser(
                userId: (decoded['user_id'] ?? '').toString(),
                email: '',
                username: memberNumber,
                course: 'standard',
                courseExpiresAt: null,
              ),
              ...userList,
            ];
          });
        }
      } else {
        message = '発行できませんでした\nHTTP ${response.statusCode} / ${decoded['message'] ?? ''}';
      }
    } catch (e) {
      message = '発行できませんでした: $e';
    }
    if (!mounted) {
      return;
    }
    // 結果のダイアログ（外をタップすれば閉じる）
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(title: const Text('会員番号の発行'), content: Text(message));
      },
    );
  }

  /// 一覧の中の同じ利用者IDの行を、渡した内容に置き換える
  void replaceUserInList(TrialUser updatedUser) {
    if (!mounted) {
      return;
    }
    setState(() {
      userList = userList.map((TrialUser user) => user.userId == updatedUser.userId ? updatedUser : user).toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('利用者一覧'),
        actions: <Widget>[
          // 再読み込み：Auth0 から一覧を読み直す
          // 会員番号を発行（メールアドレスを持たない人用）
          IconButton(onPressed: isLoading ? null : issueMemberNumber, icon: const Icon(Icons.person_add)),
          IconButton(onPressed: isLoading ? null : loadUserList, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage.isNotEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(errorMessage, style: const TextStyle(color: Colors.red)),
              ),
            )
          : ListView.separated(
              itemCount: userList.length,
              separatorBuilder: (BuildContext context, int index) => const Divider(height: 1),
              itemBuilder: (BuildContext context, int index) {
                final TrialUser user = userList[index];
                return ListTile(
                  // 「パスワードを戻してほしい」お願いのある人には赤い印（馬眼力の赤い印）
                  leading: user.passwordResetRequestedAt != null ? const Icon(Icons.error, color: Colors.red) : null,
                  title: Text(user.displayName),
                  subtitle: Text(
                    'コース: ${user.course ?? '(なし)'} / 期限: ${user.courseExpiresAt ?? '(なし)'}'
                    '${user.passwordResetRequestedAt != null ? '\nパスワードを戻してほしいお願いがあります' : ''}',
                  ),
                  trailing: const Icon(Icons.edit),
                  onTap: () => openCourseDialog(user),
                );
              },
            ),
    );
  }
}
