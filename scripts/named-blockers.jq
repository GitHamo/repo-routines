# The issues that a text names as blockers, one number per line. Input: a list of texts, such as an
# issue's body and comments. $repo: OWNER/NAME, so that full addresses of its issues count as well.
#
# Recognised, in any case:
#   - a line or sentence that starts with "Blocked by #1, #2 (a title) and #3", also "blocked on" and
#     "depends on", or that says it of this issue: "It is blocked by", "This issue depends on"
#   - a list below a line that says only that, such as a heading "Blocked by". Of each list item the
#     first issue counts, with those joined to it as above. Other text after the list ends it.
# What a sentence says of another issue does not count, nor do denials, code, quotes, hidden comments
# and other repositories.

def ref: "(?<![\\w/])#\\d+(?!\\w)";
def refs: ref + "(?:(?:\\s*\\([^)#]*\\))?(?:\\s*,\\s*(?:and\\s+)?|\\s*&\\s*|\\s+and\\s+)(?:by\\s+|on\\s+)?" + ref + ")*";
def numbers: [scan("#(\\d+)")[0] | tonumber];
def first_refs: [match(refs).string][:1] | map(numbers) | add // [];

def statement:
  "(?:^\\W*|[.;!?]\\s+)(?:(?:it|this|(?:this|the) (?:issue|ticket)) (?:(?:is|also|still|currently) )*)?"
  + "(?:blocked (?:by|on)|depends on)[:\\s]*(?:issues?\\s+)?(" + refs + ")";

# "[Title](address)", a bare address and "OWNER/NAME#1" of this repository become "#1".
def short_refs:
  ($repo | gsub("\\."; "\\.")) as $name
  | gsub("https://github\\.com/" + $name + "/issues/(?<n>\\d+)(?:[#?][^\\s)]*)?"; "#" + .n; "i")
  | gsub("(?<before>^|[\\s(,:])" + $name + "(?<r>#\\d+)"; .before + .r; "i")
  | gsub("\\[[^\\]]*\\]\\((?<r>#\\d+)\\)"; .r);

# One line without inline code and emphasis; a bullet is always "-".
def plain: gsub("`[^`]*`"; "") | sub("^(?<indent>\\s*)[*+]\\s"; .indent + "- ") | gsub("[*_]"; "") | ascii_downcase;

def named:
  gsub("\r"; "") | gsub("<!--[\\s\\S]*?-->"; "") | short_refs
  | reduce split("\n")[] as $raw ({code: false, section: false, listed: false, found: []};
      ($raw | plain) as $line
      | if $raw | test("^\\s*(?:```|~~~)") then .code |= not
        elif .code or ($raw | test("^\\s*>")) then .
        elif $line | test("^\\W*(?:blocked (?:by|on)|depends on|blockers?)\\W*$") then .section = true | .listed = false
        else
          .found += [$line | scan(statement)[0] | numbers[]]
          | if .section | not then .
            elif $raw | test("^\\s*(?:#{1,6}\\s|\\*\\*[^#])") then .section = false
            elif $line | test("^\\W*(?:\\d+[.)]\\s+)?(?:none|nothing|n/a)\\b") then .section = false
            elif $line | test("^\\s*(?:-|\\d+[.)])\\s|^\\W*#\\d") then .found += ($line | first_refs) | .listed = true
            elif .listed and ($line | test("^\\S")) then .section = false
            else . end
        end)
  | .found;

[.[] | . // "" | named[]] | unique[]
