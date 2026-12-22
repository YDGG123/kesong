/// 账号相关操作失败的提示（插件网关与本地校验共用）。
class AccountHttpException implements Exception {
  const AccountHttpException(this.message);

  final String message;

  @override
  String toString() => message;
}
