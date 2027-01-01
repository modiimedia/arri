/// The kinds of procedure. See "Overview" in the Arri RPC spec.
enum RpcKind {
  /// One input, one output
  unary('unary', 'a unary procedure'),

  /// One input, a stream of outputs
  outStream('out_stream', 'an output stream'),

  /// A stream of inputs, one output
  inStream('in_stream', 'an input stream'),

  /// A stream of inputs and a stream of outputs
  duplexStream('duplex_stream', 'a bidirectional stream');

  const RpcKind(this.serialValue, this.description);

  /// How the kind is written in the app definition
  final String serialValue;

  /// e.g. "an output stream"
  final String description;

  bool get hasInputStream => this == inStream || this == duplexStream;
  bool get hasOutputStream => this == outStream || this == duplexStream;
}
