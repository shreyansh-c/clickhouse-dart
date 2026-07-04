
import '../errors.dart';
import 'reader.dart';

// Common ClickHouse server error codes — from src/Common/ErrorCodes.cpp
abstract final class ClickHouseErrorCode {
  static const int syntaxError = 62;
  static const int unknownFunction = 46;
  static const int unknownIdentifier = 47;
  static const int unknownTable = 60;
  static const int tableAlreadyExists = 57;
  static const int databaseNotFound = 81;
  static const int databaseAlreadyExists = 82;
  static const int illegalTypeOfArgument = 43;
  static const int numberOfArgumentsDoesntMatch = 42;
  static const int cannotConvertType = 70;
  static const int timeoutExceeded = 159;
  static const int memoryLimitExceeded = 241;
  static const int networkError = 210;
  static const int authenticationFailed = 516;
  static const int unknownUser = 192;
  static const int wrongPassword = 193;
  static const int sessionNotFound = 372;
  static const int sessionIsLocked = 373;
  static const int readOnly = 36;
}

class ClickHouseException implements ClickHouseError {
  final int code;
  final String name;
  final String message;
  final String stackTrace;
  final List<ClickHouseException> nested;

  const ClickHouseException({
    required this.code,
    required this.name,
    required this.message,
    required this.stackTrace,
    this.nested = const [],
  });

  @override
  String toString() => 'ClickHouseException(code: $code, message: $message)';
}

Future<ClickHouseException> decodeException(ClickHouseReader reader) async {
  final exceptions = <_RawException>[];
  while (true) {
    final ex = await _RawException.decode(reader);
    exceptions.add(ex);
    if (!ex.hasNested) break;
  }

  final first = exceptions.first;
  return ClickHouseException(
    code: first.code,
    name: first.name,
    message: first.message,
    stackTrace: first.stackTrace,
    nested: exceptions.length > 1
        ? exceptions.skip(1).map((e) => ClickHouseException(
              code: e.code,
              name: e.name,
              message: e.message,
              stackTrace: e.stackTrace,
            )).toList()
        : [],
  );
}

class _RawException {
  final int code;
  final String name;
  final String message;
  final String stackTrace;
  final bool hasNested;

  const _RawException({
    required this.code,
    required this.name,
    required this.message,
    required this.stackTrace,
    required this.hasNested,
  });

  static Future<_RawException> decode(ClickHouseReader reader) async {
    final code = await reader.readInt32();
    final name = await reader.readString();
    var message = await reader.readString();
    final stackTrace = await reader.readString();
    final hasNested = await reader.readBool();

    // Strip the "ExceptionName: " prefix from the message (trimming both
    // leading and trailing whitespace).
    if (message.startsWith('$name:')) {
      message = message.substring(name.length + 1).trim();
    }

    return _RawException(
      code: code,
      name: name,
      message: message,
      stackTrace: stackTrace,
      hasNested: hasNested,
    );
  }
}
