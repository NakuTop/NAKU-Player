import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_subtitle_catalogs.dart';

void main() {
  if (!Platform.isMacOS) return;
  const listing =
      '<input name="subhd_search">'
      '<div><div class="view-text"><a href="/a/c1">Test.2026.chs</a>'
      '</div>简体</div>';
  late Dio dio;
  late int reads;
  late CinemaSubtitleCatalogs catalogs;
  setUp(() {
    reads = 0;
    dio = Dio();
    catalogs = CinemaSubtitleCatalogs(dio);
  });
  tearDown(() => dio.close(force: true));

  Future<CinemaSubtitleCatalogResult> search() =>
      catalogs.search('Test', 'movie', source: 'subhd');

  test(
    'SubHD retries a transient timeout once and caches the listing',
    () async {
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            reads++;
            if (reads == 1) {
              handler.reject(
                DioException.connectionTimeout(
                  timeout: const Duration(seconds: 1),
                  requestOptions: request,
                ),
              );
              return;
            }
            handler.resolve(Response(requestOptions: request, data: listing));
          },
        ),
      );
      final result = await search();
      expect(result.status['SubHD'], '1 条');
      expect(result.rows.single['kind'], 'package');
      expect(result.rows.single['lang'], 'zh');
      expect((await search()).rows, result.rows);
      expect(reads, 2);
    },
  );

  test('two timeouts stop without caching a negative lookup', () async {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          reads++;
          if (reads <= 2) {
            handler.reject(
              DioException.receiveTimeout(
                timeout: const Duration(seconds: 1),
                requestOptions: request,
              ),
            );
            return;
          }
          handler.resolve(Response(requestOptions: request, data: listing));
        },
      ),
    );
    expect((await search()).status['SubHD'], contains('超时'));
    expect(reads, 2);
    expect((await search()).rows, hasLength(1));
    expect(reads, 3);
  });

  test('browser verification never triggers another request', () async {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          reads++;
          handler.resolve(
            Response(requestOptions: request, data: '<html>captcha</html>'),
          );
        },
      ),
    );
    final result = await search();
    expect(result.rows, isEmpty);
    expect(result.status['SubHD'], contains('验证'));
    expect(reads, 1);
  });

  test('access denial is final', () async {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          reads++;
          handler.reject(
            DioException.badResponse(
              statusCode: 403,
              requestOptions: request,
              response: Response(requestOptions: request, statusCode: 403),
            ),
          );
        },
      ),
    );
    final result = await search();
    expect(result.rows, isEmpty);
    expect(result.status['SubHD'], contains('403'));
    expect(reads, 1);
  });
}
