import 'package:cctv380_pro/config/env_config.dart';
import 'package:cctv380_pro/models/camera_config.dart';
import 'package:cctv380_pro/protocol/v380_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('EnvConfig.camerasFromMap parses configured cameras and stays mutable', () {
    final cams = EnvConfig.camerasFromMap({
      'CCTV_1_ID': 'cam_1',
      'CCTV_1_NAME': 'Kamera Depan',
      'CCTV_1_IP': '192.168.1.100',
      'CCTV_1_PORT': '8800',
      'CCTV_1_DEVICE_ID': '12345678',
      'CCTV_1_MAC': 'aa:bb:cc:dd:ee:01',
      'CCTV_1_USERNAME': 'admin',
      'CCTV_1_PASSWORD': 'test_password',
      'CCTV_1_HD': 'true',
      'CCTV_2_IP': '192.168.1.101',
      'CCTV_2_DEVICE_ID': '87654321',
      'CCTV_2_PASSWORD': 'test_password_2',
      'CCTV_2_HD': 'false',
    });

    expect(cams.length, 2);
    expect(cams[0].id, 'cam_1');
    expect(cams[0].ip, '192.168.1.100');
    expect(cams[0].deviceId, 12345678);
    expect(cams[0].password, 'test_password');
    expect(cams[0].hdQuality, isTrue);

    expect(cams[1].id, 'cam_87654321');
    expect(cams[1].name, 'CCTV 2');
    expect(cams[1].hdQuality, isFalse);

    cams[0] = cams[0].copyWith(name: 'Updated');
    expect(cams[0].name, 'Updated');
  });

  test('CameraConfig.defaultCameras returns mutable list without .env', () {
    final cams = CameraConfig.defaultCameras();
    expect(cams, isA<List<CameraConfig>>());
    expect(
      () => cams.add(
        const CameraConfig(
          id: 'cam_tmp',
          name: 'Tmp',
          ip: '192.168.1.200',
          deviceId: 11223344,
        ),
      ),
      returnsNormally,
    );
  });

  test('V380Discovery.parseResponse parses NVDEVRESULT payload', () {
    const sample =
        'NVDEVRESULT^200^aa:bb:cc:dd:ee:01^192.168.1.100^255.255.255.0^192.168.1.1^5040^5050^5051^8800^7050^5040^12345678^0^1000';
    final dev = V380Discovery.parseResponse(sample, '192.168.1.100');
    expect(dev, isNotNull);
    expect(dev!.ip, '192.168.1.100');
    expect(dev.mac, 'aa:bb:cc:dd:ee:01');
    expect(dev.port, 8800);
    expect(dev.deviceId, 12345678);
  });
}
