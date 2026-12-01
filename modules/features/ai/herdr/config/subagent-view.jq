# Renders a Claude Code transcript line: the prompt, the agent's text, each
# tool call and the first lines of its result.
def clip($n): if length > $n then .[0:$n] + "…" else . end;
def first_lines($n):
  split("\n") | (if length > $n then .[0:$n] + ["…"] else . end) | map(clip(200)) | join("\n    ");
def dim: "\u001b[2m\(.)\u001b[0m";
def bold: "\u001b[1m\(.)\u001b[0m";

select(.type == "user" or .type == "assistant")
| .message.content
| if type == "string" then "\("▶ " + clip(2000) | bold)\n\n"
  else
    .[]
    | if .type == "text" then "\(.text)\n\n"
      elif .type == "tool_use" then
        "● \(.name | bold) \(.input | .command // .file_path // .pattern // .url // .description // tostring
          | tostring | gsub("\n"; " ") | clip(160))\n"
      elif .type == "tool_result" then
        "  ⎿ \(.content | if type == "array" then map(.text // "") | join("\n") else tostring end
          | first_lines(4) | dim)\n"
      else empty
      end
  end
