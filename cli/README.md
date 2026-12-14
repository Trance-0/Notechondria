# Notechondria MCP CLI

`notechondria-mcp` runs a [Model Context Protocol](https://modelcontextprotocol.io)
server over stdio. It uses the same `ntc_` API key and tool names as the
[hosted server](../docs/server/mcp.md). The CLI talks to `/api/v1/` and
has no third-party runtime dependencies.

## Install the stable release

Use Python 3.9 or newer. Download `notechondria_mcp-0.1.204-py3-none-any.whl`
from the [v0.1.204 GitHub release](https://github.com/Trance-0/Notechondria/releases/tag/v0.1.204).
In the download directory, install the wheel directly.

```bash
python -m pip install --no-index --upgrade ./notechondria_mcp-0.1.204-py3-none-any.whl
```

The CLI ships as a GitHub release asset. No PyPI account or package index
is required. For later releases use the wheel attached to the
[latest stable release](https://github.com/Trance-0/Notechondria/releases/latest).

## Configure

In Settings, rotate your API key and copy the `ntc_` value immediately.
Rotation invalidates the previous key. Keep the key out of source control
and use environment variables or a private configuration file.

```bash
export NOTECHONDRIA_API_URL="https://notechondria.trance-0.com/api/v1"
export NOTECHONDRIA_API_KEY="ntc_xxxxxxxx"
```

The default configuration file is `~/.notechondria/config.json`.
Override the path with `NOTECHONDRIA_CONFIG`.

```json
{ "api_url": "https://notechondria.trance-0.com/api/v1", "api_key": "ntc_xxxx" }
```

## Run

```bash
notechondria-mcp check    # verify config + backend connectivity
notechondria-mcp          # serve MCP over stdio (default)
notechondria-mcp batch tasks.jsonl   # bulk tool calls (see below)
```

### Batch mode (bulk imports)

For bulk jobs — importing a syllabus of deadlines, creating many
notes — skip the per-call JSON-RPC envelope and feed `batch` a
newline-delimited JSON file (or stdin with `-`), one
`{"tool": <name>, "arguments": {...}}` per line. Blank lines and
`#` comments are skipped; one JSON result is printed per line and
per-item failures do not stop the run (add `--stop-on-error` to
abort on the first failure). Exit code 0 = all items succeeded.

```bash
cat > syllabus.jsonl <<'EOF'
{"tool": "create_event", "arguments": {"title": "Read chapter 4", "event_date": "2026-07-15"}}
{"tool": "create_event", "arguments": {"title": "Problem set 2", "event_date": "2026-07-17", "difficulty_weight": 3}}
EOF
notechondria-mcp batch syllabus.jsonl
```

List before creating in bulk (`list_events` / `list_notes`) so reruns
do not duplicate existing items.

### Create a course, then bind a repository

Use `create_course` with `{"title":"Physics","from_template":true}` to
create two starter notes. Set `template_locale` to `zh` for Chinese or `en`
for English. Course metadata is public. Review the
[course sharing and repository guide](../docs/integrations/course-repo-format.md)
before adding private content.

1. Export the course from the app and put its files in a dedicated repository.
   Authorize the GitHub App in Settings. Check `github_app_status` and
   `list_github_repos`. Use a different repository for account backups.
2. Call `set_course_git` with the returned course ID, `repo` and `branch`.
   Binding leaves writes off by default. The branch must already exist.
3. Call `import_course_git` with only `course_id`. Review the sections,
   counts and warnings. To apply, repeat with the returned `revision`.
   If files or local notes change, preview again.

For example, these are separate batch inputs for course 9. Run the second
only after reviewing the first result and replacing the placeholder.

```json
{"tool":"import_course_git","arguments":{"course_id":9}}
```

```json
{"tool":"import_course_git","arguments":{"course_id":9,"revision":"REVIEWED_REVISION"}}
```

`connect_github_app` checks the verified `installation_id` from
`github_app_status` and optionally selects `repo_full_name` for profile
backups. Installation authorization stays in Settings.

Only enable `sync_enabled` in `set_course_git` if you want to write changes
back to mapped files. Enabling it allows both idle writes and immediate
`sync_course_git` calls. The course configuration can further restrict paths.

### Wire into an agent host

Most desktop agent hosts launch an MCP server over stdio. Example
(generic `mcpServers` config shape):

```json
{
  "mcpServers": {
    "notechondria": {
      "command": "notechondria-mcp",
      "env": {
        "NOTECHONDRIA_API_URL": "https://notechondria.trance-0.com/api/v1",
        "NOTECHONDRIA_API_KEY": "ntc_xxxxxxxx"
      }
    }
  }
}
```

### Project configuration

The project [.mcp.json](../.mcp.json) launches `notechondria-mcp` from
`PATH`. Set `NOTECHONDRIA_API_KEY` in the host environment. Override
`NOTECHONDRIA_API_URL` to select a different deployment.

## Tools

Use `tools/list` for current schemas. Both servers include the baseline
instructions and the user's `mcp_skill_md` from Settings in `initialize`.
Keep `cli/notechondria_mcp/tools.py` aligned with the handlers in
`backend/mcp/`. See the [tool reference](../docs/server/mcp.md) and
[CLI migration guide](../docs/integrations/mcp-cli-migration.md).

## Develop and test

Jenkins runs the CLI tests against a fake backend, builds the wheel and
checks the artifact name against `VERSION`. Publish only the wheel from
the verified stable release.
