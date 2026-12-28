/// 账号相关操作失败的提示（插件网关与本地校验共用）。
///
/// 文案直接面向用户，`toString()` 返回中文消息本身，界面可直接展示。
class AccountHttpException implements Exception {
  const AccountHttpException(this.message);

  final String message;

  @override
  String toString() => message;
}
