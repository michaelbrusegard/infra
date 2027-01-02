-- Tool use and failures per model and tool. A result failed if its harness
-- flagged it, or if its text holds a shell's own error or a nonzero exit
-- code. The flag alone misses most: a pipe or a later command hides a failed
-- one, and Codex sets no flag at all. flagged counts the results the flag
-- does catch. The text can also be a log or a file that quotes an error, so
-- failures is an estimate.
-- A tool call ID is one invocation, so copies of the call or its result in
-- other files or later requests count once.
WITH
    '(no matches found: |command not found|(^|\\n|\n)(zsh:\\d*:|\\(eval\\):\\d+:|(/\\S+/)?(ba)?sh: line \\d+:) |"exit_code":[1-9]|(^|\n)(Exit code:?|Process exited with code) [1-9])' AS error_text,
    tool_calls AS (
        SELECT b.tool_call_id AS id, any(b.tool_name) AS tool, any(model) AS model
        FROM llm.messages FINAL ARRAY JOIN blocks AS b
        WHERE output AND b.type = 'tool_call' AND b.tool_call_id != ''
        GROUP BY id),
    results AS (
        SELECT b.tool_call_id AS id, max(b.is_error) AS is_flagged, max(match(b.text, error_text)) AS errored
        FROM llm.messages FINAL ARRAY JOIN blocks AS b
        WHERE b.type = 'tool_result' AND b.tool_call_id != ''
        GROUP BY id)
SELECT model, tool, count() AS uses,
    countIf(is_flagged OR (errored AND lower(tool) IN ('bash', 'shell', 'exec', 'exec_command', 'terminal'))) AS failures,
    countIf(is_flagged) AS flagged
FROM tool_calls INNER JOIN results USING (id)
GROUP BY model, tool
ORDER BY failures DESC, uses DESC
LIMIT 50
