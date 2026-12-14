import 'package:flutter_test/flutter_test.dart';
import 'package:stickerlab/tiktok.dart';

void main() {
  test('saca el link de TikTok del texto copiado', () {
    expect(TikTok.findLink('Mirá esto https://vm.tiktok.com/ZMabc123/ jaja'), 'https://vm.tiktok.com/ZMabc123/');
    expect(TikTok.findLink('https://www.tiktok.com/@user/video/7106594312292453675?is_from_webapp=1'),
        'https://www.tiktok.com/@user/video/7106594312292453675?is_from_webapp=1');
    expect(TikTok.findLink('https://vt.tiktok.com/ZS1/'), 'https://vt.tiktok.com/ZS1/');
    expect(TikTok.findLink('https://youtube.com/watch?v=1'), isNull);
    expect(TikTok.findLink(''), isNull);
  });
}
