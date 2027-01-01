import 'package:cnh_tms/core/config/app_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only the production server goes without the TEST ribbon', () {
    expect(AppConfig.isProduction('https://api.vistarlogitek.com/api/v1/tool-management'), isTrue);
    for (final other in [
      'https://uat-api.vistarlogitek.com/api/v1/tool-management',
      'http://localhost:4000/api/v1',
      'https://api.vistarlogitek.com.example.com/api/v1',
    ]) {
      expect(AppConfig.isProduction(other), isFalse, reason: other);
    }
  });
}
