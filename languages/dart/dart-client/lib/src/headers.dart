import 'dart:collection';

/// Headers that map to fields of specific message types, in canonical order. They can't be used as
/// custom headers.
const reservedHeaders = <String>[
  'req-id',
  'content-type',
  'accept',
  'client-version',
  'msg-id',
  'last-msg-id',
  'heartbeat-interval',
  'reason',
];

final _reservedHeaderSet = reservedHeaders.toSet();

bool isReservedHeader(String lowercaseKey) =>
    _reservedHeaderSet.contains(lowercaseKey);

/// Header keys starting with this prefix are reserved for transport bindings (e.g. the HTTP
/// binding's `arri-connection-id`). They can't be used as custom headers.
const bindingHeaderPrefix = 'arri-';

bool isBindingHeader(String lowercaseKey) =>
    lowercaseKey.startsWith(bindingHeaderPrefix);

final _httpTokenRegex = RegExp(r"^[A-Za-z0-9!#$%&'*+.^_`|~-]+$");

/// Header keys may only contain HTTP token characters. They are case-insensitive.
bool isValidHeaderKey(String key) => _httpTokenRegex.hasMatch(key);

final _printableAsciiOrTabRegex = RegExp(r'^[\t\x20-\x7E]*$');

/// Header values may only contain printable ASCII characters (0x20-0x7E) and tabs.
bool isValidHeaderValue(String value) =>
    _printableAsciiOrTabRegex.hasMatch(value);

/// Removes leading and trailing spaces and tabs.
String trimHeaderValue(String value) {
  var start = 0;
  var end = value.length;
  while (start < end && _isSpaceOrTab(value.codeUnitAt(start))) {
    start++;
  }
  while (end > start && _isSpaceOrTab(value.codeUnitAt(end - 1))) {
    end--;
  }
  return start == 0 && end == value.length
      ? value
      : value.substring(start, end);
}

bool _isSpaceOrTab(int codeUnit) => codeUnit == 0x20 || codeUnit == 0x09;

/// The custom headers of a message. They mean the same thing on every transport (e.g.
/// `authorization`).
///
/// - Keys are case-insensitive and stored lowercase.
/// - Keys must be HTTP token characters.
/// - Reserved keys (see [reservedHeaders]) and keys starting with `arri-` can't be used.
/// - Values have leading and trailing spaces and tabs removed, and may only contain printable
///   ASCII characters and tabs.
///
/// Invalid input throws an [ArgumentError].
class ArriHeaders extends IterableBase<MapEntry<String, String>> {
  final _map = <String, String>{};

  ArriHeaders();

  /// Every entry is added with [append], so keys that differ only in case are joined
  factory ArriHeaders.from(Map<String, String> input) {
    final result = ArriHeaders();
    for (final entry in input.entries) {
      result.append(entry.key, entry.value);
    }
    return result;
  }

  /// The value of the header, or null if it isn't present
  String? operator [](String key) => _map[key.toLowerCase()];

  /// Set a header, replacing any existing value
  void operator []=(String key, String value) {
    final (normalizedKey, normalizedValue) = _validate(key, value);
    _map[normalizedKey] = normalizedValue;
  }

  /// Add a value to a header. If the header already exists the values are joined with `", "`.
  void append(String key, String value) {
    final (normalizedKey, normalizedValue) = _validate(key, value);
    final existing = _map[normalizedKey];
    _map[normalizedKey] =
        existing == null ? normalizedValue : '$existing, $normalizedValue';
  }

  bool containsKey(String key) => _map.containsKey(key.toLowerCase());

  String? remove(String key) => _map.remove(key.toLowerCase());

  Iterable<String> get keys => _map.keys;

  /// The headers as a plain map with lowercase keys
  Map<String, String> toMap() => Map.of(_map);

  @override
  int get length => _map.length;

  @override
  Iterator<MapEntry<String, String>> get iterator => _map.entries.iterator;

  @override
  String toString() => 'ArriHeaders($_map)';
}

(String, String) _validate(String key, String value) {
  if (!isValidHeaderKey(key)) {
    throw ArgumentError.value(
      key,
      'key',
      'Header keys may only contain valid HTTP token characters',
    );
  }
  final normalizedKey = key.toLowerCase();
  if (isReservedHeader(normalizedKey)) {
    throw ArgumentError.value(
      key,
      'key',
      '"$normalizedKey" is a reserved header and cannot be used as a custom header',
    );
  }
  if (isBindingHeader(normalizedKey)) {
    throw ArgumentError.value(
      key,
      'key',
      'Header keys starting with "$bindingHeaderPrefix" are reserved for transport bindings',
    );
  }
  final normalizedValue = trimHeaderValue(value);
  if (!isValidHeaderValue(normalizedValue)) {
    throw ArgumentError.value(
      value,
      'value',
      'Invalid value for header "$normalizedKey". Header values may only contain printable ASCII characters and tabs',
    );
  }
  return (normalizedKey, normalizedValue);
}
