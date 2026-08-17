import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/service/api_exception.dart';
import 'package:lifescale_mobile/features/account/data/account_repository.dart';
import 'package:lifescale_mobile/features/account/data/mock_account_repository.dart';

void main() {
  final repository = MockAccountRepository();

  test('固定验证码完成成功注册', () async {
    final result = await repository.register(
      email: 'alice@example.com',
      phone: '+8613800000000',
      password: 'password01',
      betaCode: 'BETA',
      code: MockAccountRepository.validCode,
    );
    expect(result, isA<RegisterSuccess>());
  });

  test('统一关键字触发可重复错误场景', () async {
    final registered = await repository.sendRegisterCode(
      email: 'registered@example.com',
      phone: '+8613800000000',
      password: 'password01',
      betaCode: 'BETA',
    );
    final invalidBeta = await repository.sendRegisterCode(
      email: 'alice@example.com',
      phone: '+8613800000000',
      password: 'password01',
      betaCode: 'INVALID',
    );
    final wrongCode = await repository.register(
      email: 'alice@example.com',
      phone: '+8613800000000',
      password: 'password01',
      betaCode: 'BETA',
      code: '000000',
    );

    expect(
      (registered as SendCodeError).code,
      ResultCode.emailAlreadyRegistered,
    );
    expect((invalidBeta as SendCodeError).code, ResultCode.betaCodeInvalid);
    expect((wrongCode as RegisterError).code, ResultCode.codeInvalid);
  });

  test('手机号可配合密码登录', () async {
    final result = await repository.login(
      identifier: '13800000000',
      password: 'password01',
    );

    expect(result, isA<LoginSuccess>());
    final user = (result as LoginSuccess).user;
    expect(user.phone, '13800000000');
    expect(user.phoneVerified, isFalse);
  });
}
