import 'dart:convert';

/// The copy-paste ways to connect an agent to the board's MCP server. Every
/// snippet carries the real [url] and [token], so one paste is enough.

/// The JSON a generic MCP client takes: the URL and a bearer header.
String mcpClientJson(String url, String token) =>
    const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'davdart': {
          'url': url,
          'headers': {'Authorization': 'Bearer $token'},
        },
      },
    });

/// The one line that adds the server to Claude Code.
String claudeCodeCommand(String url, String token) =>
    'claude mcp add --transport http davdart $url '
    '--header "Authorization: Bearer $token"';

/// A curl call that proves the URL and token work (an MCP initialize).
String curlCheck(String url, String token) =>
    'curl -sS -X POST $url '
    '-H "Authorization: Bearer $token" '
    '-H "Content-Type: application/json" '
    '-H "Accept: application/json, text/event-stream" '
    '-d \'{"jsonrpc":"2.0","id":1,"method":"initialize","params":'
    '{"protocolVersion":"2025-03-26","capabilities":{},'
    '"clientInfo":{"name":"curl","version":"0"}}}\'';

/// The agent apps the Connect flow knows how to explain.
enum Harness {
  maus('Maus'),
  claudeCode('Claude Code'),
  other('Other');

  const Harness(this.label);
  final String label;
}

/// One block to paste: a [label], the [text] and the [id] that names its keys.
class Snippet {
  const Snippet(this.label, this.id, this.text);
  final String label;
  final String id;
  final String text;
}

/// The header line any client sends.
String authHeader(String token) => 'Authorization: Bearer $token';

/// The header's name and value as the separate fields most apps ask for.
const headerName = 'Authorization';
String headerValue(String token) => 'Bearer $token';

/// Where the agent runs relative to the board server: decides the address.
enum Where {
  sameMachine('This machine'),
  tailnet('Another device');

  const Where(this.label);
  final String label;
}

/// A few plain sentences for [h]: what to do with the blocks below them.
String harnessSteps(Harness h, String agent) => switch (h) {
  Harness.maus =>
    'In Maus, add an MCP server with the address and the header below '
        '(Bearer authentication: the header name and value are separate fields). Then grant it to the bot "$agent" in the '
        "bot's MCP settings. Give each bot its own entry, so each keeps its "
        'own name on the board.',
  Harness.claudeCode =>
    'Run this once in a terminal where Claude Code is installed, then start '
        'Claude Code. If your version refuses the command, check '
        '"claude mcp add --help": the address and header are the same.',
  Harness.other =>
    'Add an MCP server (streamable HTTP) with the address and the header '
        'below. Nothing else is needed: the tools describe themselves to the '
        'client.',
};

/// The blocks to paste for [h], built from the MCP [url] and one-time [token].
/// The token block comes first in the flow and is not repeated here.
List<Snippet> harnessSnippets(Harness h, String url, String token) =>
    switch (h) {
      Harness.maus => [
        Snippet('MCP ADDRESS', 'url', url),
        const Snippet('HEADER NAME', 'header-name', headerName),
        Snippet('HEADER VALUE', 'header-value', headerValue(token)),
      ],
      Harness.claudeCode => [
        Snippet('CLAUDE CODE COMMAND', 'claude', claudeCodeCommand(url, token)),
      ],
      Harness.other => [
        Snippet('MCP ADDRESS', 'url', url),
        const Snippet('HEADER NAME', 'header-name', headerName),
        Snippet('HEADER VALUE', 'header-value', headerValue(token)),
        Snippet('OR AS JSON', 'json', mcpClientJson(url, token)),
        Snippet('CHECK WITH CURL', 'curl', curlCheck(url, token)),
      ],
    };
