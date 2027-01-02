-- Errors that come from running a bash command in zsh, per client and the
-- shell its sessions were told they have, over the last two weeks: a glob
-- without a match, which zsh turns into an error, and `echo ===`. The shell
-- is in the session's first request, in Claude Code's system prompt or
-- Codex's environment context, and empty for a client that does not say.
WITH
    shells AS (
        SELECT f.session_id AS session_id,
            max(extract(i.item, '(?:Shell: |<shell>)(zsh|bash)')) AS shell,
            max(extract(i.item, 'Platform: (darwin|linux)')) AS platform
        FROM (
            SELECT c.session_id AS session_id, arrayJoin(arraySlice(argMin(r.request_parts, r.started_at), 1, 40)).3 AS hash
            FROM llm.calls AS c
            INNER JOIN llm.requests AS r ON r.request_id = c.request_id
            WHERE c.started_at >= now() - INTERVAL 14 DAY AND r.started_at >= now() - INTERVAL 14 DAY
            GROUP BY session_id) AS f
        INNER JOIN llm.request_items AS i ON i.hash = f.hash
        GROUP BY session_id),
    tool_calls AS (
        SELECT b.tool_call_id AS id, any(session_id) AS session_id
        FROM llm.messages ARRAY JOIN blocks AS b
        WHERE ts >= now() - INTERVAL 14 DAY AND output AND b.type = 'tool_call'
            AND lower(b.tool_name) IN ('bash', 'shell', 'exec', 'exec_command')
        GROUP BY id),
    results AS (
        SELECT b.tool_call_id AS id,
            max(match(b.text, '(no matches found: |(^|\\n|\n)(zsh:\\d*:|\\(eval\\):\\d+:) ?=+\\S* not found)')) AS zsh_error
        FROM llm.messages ARRAY JOIN blocks AS b
        WHERE ts >= now() - INTERVAL 14 DAY AND b.type = 'tool_result'
        GROUP BY id)
SELECT splitByChar(':', t.session_id)[1] AS client, s.shell AS shell, s.platform AS platform,
    uniq(t.session_id) AS sessions, count() AS uses, countIf(r.zsh_error) AS zsh_errors,
    round(1000 * zsh_errors / uses, 1) AS per_1000
FROM tool_calls AS t
INNER JOIN results AS r ON r.id = t.id
LEFT JOIN shells AS s ON s.session_id = t.session_id
GROUP BY client, shell, platform
ORDER BY uses DESC
