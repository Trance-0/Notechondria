// Keep diagnostics useful without persisting credentials from arbitrary
// backend errors, signed links or older versions of the log buffer.
final _url = RegExp(r'''https?://[^\s<>"']+''', caseSensitive: false);
final _userInfo = RegExp(r'^(https?://)[^/?#]*@', caseSensitive: false);
final _scheme = RegExp(r'\b([Bb]earer|Basic|Token)\s+[A-Za-z0-9._~+/=\-]+');
final _secretField = RegExp(
  r'''(\b(?:[a-z_]*token|[a-z_]*password|[a-z_]*secret|api_?key(?:_prefix|_hash)?|pat|passphrase|credentials?|authorization|cookie|link_challenge|casdoor_identity|invitation_code|private_key|(?:code|state)(?=\s*=|['"]))\b['"]?\s*[:=]\s*)'''
  r'''(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|(?:(?:token|bearer|basic)\s+)?[^\s,;}\]]+)''',
  caseSensitive: false,
);
final _key = RegExp(r'\b(?:ntc_|gh[pousr]_|github_pat_)[\w-]+'
    r'|\beyJ[\w-]+\.[\w-]+\.[\w-]+');
final _legacy = RegExp(r"""(new prefix |Casdoor identity )('[^']*'|[^\s;]+)""");

/// Remove URL credentials, queries and fragments, authorization headers,
/// named secrets and known key formats before logs can be saved or copied.
String redactLogText(String text) => text
    .replaceAllMapped(_url, (m) {
      final url = m[0]!;
      final cut = url.indexOf(RegExp('[?#]'));
      final base = cut < 0 ? url : url.substring(0, cut);
      return base.replaceFirstMapped(_userInfo, (m) => m[1]!);
    })
    .replaceAllMapped(_scheme, (m) => '${m[1]} <redacted>')
    .replaceAllMapped(_secretField, (m) => '${m[1]}<redacted>')
    .replaceAllMapped(_legacy, (m) => '${m[1]}<redacted>')
    .replaceAll(_key, '<redacted>');
