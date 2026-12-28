# Makes the output of a command fit to publish in an issue: without secrets, colours and what GitHub or a kit
# script would read as more than text, and cut to its end. Input: the raw text. $secrets: values to remove, the
# longest first. Patterns cannot know every secret; they catch the usual forms.

def removed: "[removed]";
def max_lines: 80;
def max_line: 300;
def max_text: 6000;

gsub("\u001b\\[[0-9;?]*[ -/]*[@-~]"; "") | gsub("\r\n?"; "\n") | gsub("[\u0000-\u0008\u000b-\u001f]"; "")
| reduce $secrets[] as $secret (.; split($secret) | join(removed))
| gsub("-----BEGIN [A-Z ]*PRIVATE KEY-----[\\s\\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|\\z)"; removed)
| gsub("\\b(?:gh[pousr]_\\w{20,}|github_pat_\\w{20,}|sk[-_][\\w-]{16,}|AIza[\\w-]{30,}|xox[abeprs]-[\\w-]{10,}|(?:AKIA|ASIA)[0-9A-Z]{16}|eyJ[\\w-]{8,}\\.[\\w-]{8,}\\.[\\w-]*)"; removed)
| gsub("(?<before>://[^\\s:/@]*:)[^\\s/@]+@"; .before + removed + "@")
| gsub("(?<before>://)[^\\s:/@]{20,}@"; .before + removed + "@")
| gsub("(?<before>\\b(?:bearer|basic)\\s+)[\\w+/=.~-]{8,}"; .before + removed; "i")
| gsub("(?<before>[\\w.-]*(?:password|passwd|[_-]pass\\b|[_-]pwd\\b|secret|token(?!s\\b)|api[_-]?key|app_key|private_key|credential)[\\w.-]*[\"']?\\s*(?:=>|[=:])\\s*)(?:\"[^\"\\n]*\"|'[^'\\n]*'|[^\\s,;]+)"; .before + removed; "i")
# No end of the code block, no hidden comment that looks like a marker.
| gsub("```"; "'''") | gsub("~~~"; "---") | gsub("<!--"; "<!- -")
| sub("\\s+\\z"; "") | split("\n") | length as $all
| .[-max_lines:] | map(if length > max_line then .[:max_line] + " [...]" else . end)
| until((map(length + 1) | add // 0) <= max_text; .[1:])
| if length < $all then ["[... \($all - length) earlier lines left out]"] + . else . end
| if . == [""] then "(no output)" else join("\n") end
