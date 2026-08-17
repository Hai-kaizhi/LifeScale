import 'dart:convert';

import 'package:dio/dio.dart';

import 'api_exception.dart';

/// 后端 HTTP 客户端（R-130 注册接入后端 HTTP 契约）。
///
/// 统一响应格式为 `code/message/data` 三段，`code=0` 成功。
/// 业务码非 0 抛 [ApiException]；网络异常等非业务错误统一包装为
/// `ApiException(code:-1,message:"网络异常，本地记录不受影响，请稍后重试")`。
///
/// 设计：薄包装 [Dio] 单例，仅暴露 `post`。`post` 解析 envelope 后
/// 将 data（JSON 对象）交给调用方自行建模，避免在客户端层硬编码领域类型，
/// 便于仓储层 mock 与扩展。
class ApiClient {
  ApiClient({required this.baseUrl}) {
    _dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        responseType: ResponseType.plain,
        // 关闭 dio 自动 JSON 解析：统一由本类 jsonDecode 处理，
        // 便于对非 JSON 错误响应做兜底（避免 dio 抛 TypeError）。
        validateStatus: (_) => true,
        headers: const {'Accept': 'application/json'},
      ),
    );
  }

  /// 后端基地址（默认 http://localhost:18080）。
  final String baseUrl;

  late final Dio _dio;

  /// 发起 POST 请求并解析统一响应包络。
  ///
  /// - [path]：相对路径，如 `/auth/register`。
  /// - [body]：请求体（JSON 可序列化）。
  /// - 返回：成功时的 `data` 字段（`Map<String,dynamic>`），可能为 `null`
  ///   （后端允许 `data:null`）。
  ///
  /// 任何非业务错误（网络、超时、解析失败、HTTP 非 2xx）都被包装成
  /// [ApiException]（code=-1），调用方不感知底层异常类型。
  Future<Map<String, dynamic>?> post<T>(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final dynamic raw = await _doRequest(path, body, null);
    return _parseEnvelope(raw);
  }

  /// 发起鉴权 POST 请求（注入 `Authorization: Bearer <accessToken>`）。
  ///
  /// v0.3.1：受保护接口（修改密码等）用此方法。401（访问令牌过期）时由上层
  /// repository 以刷新令牌轮换后重试，本方法只注入令牌与解析包络。
  Future<Map<String, dynamic>?> authedPost(
    String path, {
    Map<String, dynamic>? body,
    required String accessToken,
  }) async {
    final dynamic raw = await _doRequest(path, body, accessToken);
    return _parseEnvelope(raw);
  }

  /// 发起鉴权 GET 请求（注入 `Authorization: Bearer <accessToken>`）。
  Future<Map<String, dynamic>?> authedGet(
    String path, {
    required String accessToken,
  }) async {
    final dynamic raw = await _doGet(path, accessToken);
    return _parseEnvelope(raw);
  }

  /// 真正发起请求并返回响应体（已禁用 dio 抛异常，统一走 envelope 解析）。
  Future<dynamic> _doRequest(
    String path,
    Map<String, dynamic>? body,
    String? accessToken,
  ) async {
    try {
      final Options options = Options(
        headers: accessToken == null
            ? null
            : {'Authorization': 'Bearer $accessToken'},
      );
      final response = await _dio.post<dynamic>(
        path,
        data: body == null ? null : jsonEncode(body),
        options: options,
      );
      // responseType=plain → response.data 是 String（或 null）。
      final data = response.data;
      if (data is String && data.isNotEmpty) {
        return jsonDecode(data);
      }
      // 极少见：非字符串/空响应。返回 null 交由 envelope 解析处理。
      if (data is Map || data is List) {
        return data;
      }
      return null;
    } on DioException catch (_) {
      // 网络异常、超时、连接拒绝等：统一文案，不暴露技术细节。
      throw const ApiException(
        code: ResultCode.unknown,
        message: '网络异常，本地记录不受影响，请稍后重试',
      );
    } catch (_) {
      throw const ApiException(
        code: ResultCode.unknown,
        message: '网络异常，本地记录不受影响，请稍后重试',
      );
    }
  }

  /// 发起鉴权 GET 请求。
  Future<dynamic> _doGet(String path, String accessToken) async {
    try {
      final response = await _dio.get<dynamic>(
        path,
        options: Options(headers: {'Authorization': 'Bearer $accessToken'}),
      );
      final data = response.data;
      if (data is String && data.isNotEmpty) {
        return jsonDecode(data);
      }
      if (data is Map || data is List) {
        return data;
      }
      return null;
    } on DioException catch (_) {
      throw const ApiException(
        code: ResultCode.unknown,
        message: '网络异常，本地记录不受影响，请稍后重试',
      );
    } catch (_) {
      throw const ApiException(
        code: ResultCode.unknown,
        message: '网络异常，本地记录不受影响，请稍后重试',
      );
    }
  }

  /// 解析 `{code,message,data}` 包络。
  ///
  /// - `code=0`：返回 `data`。
  /// - `code!=0`：抛 [ApiException]（code/message 取自响应）。
  /// - 非 JSON / 字段缺失：包装为未知错误。
  Map<String, dynamic>? _parseEnvelope(dynamic raw) {
    if (raw is! Map) {
      throw const ApiException(
        code: ResultCode.unknown,
        message: '网络异常，本地记录不受影响，请稍后重试',
      );
    }
    final code = raw['code'];
    final message = raw['message'];
    final intCode = code is int
        ? code
        : int.tryParse(code?.toString() ?? '') ?? ResultCode.unknown;
    if (intCode != ResultCode.success) {
      final msg = message?.toString();
      throw ApiException(
        code: intCode,
        message: (msg != null && msg.isNotEmpty) ? msg : '请求失败，请稍后重试',
      );
    }
    final data = raw['data'];
    if (data == null) return null;
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    // 成功但 data 不是对象：交由调用方按需处理。这里返回 null，
    // 让上层判断（如仅关心 code 的接口）。
    return null;
  }
}
