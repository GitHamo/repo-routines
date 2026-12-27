# The issues that a text names as blockers, one number per line. Input: a list of texts, such as an
# issue's body and comments. $repo: OWNER/NAME, so that full addresses of its issues count as well.
#
# Recognised: "Blocked by #1, #2 and #3" (also "blocked on", "depends on") anywhere in a sentence, and
# a list below a line that says only that, such as a heading "Blocked by". Of each list item the
# first issue counts. Code, quotes and hidden comments do not count, nor do other repositories.

def ref: "(?<![\\w/])#\\d+(?!\\w)";
def refs: ref + "(?:(?:\\s*,\\s*(?:and\\s+)?|\\s*&\\s*|\\s+and\\s+)" + ref + ")*";
def numbers: [scan("#(\\d+)")[0] | tonumber];
def first_refs: [match(refs).string][:1] | map(numbers) | add // [];

# "[Title](address)" and a bare address of an issue in this repository become "#1".
def short_refs:
  gsub("https://github\\.com/" + ($repo | gsub("\\."; "\\.")) + "/issues/(?<n>\\d+)(?:[#?][^\\s)]*)?"; "#" + .n; "i")
  | gsub("\\[[^\\]]*\\]\\((?<r>#\\d+)\\)"; .r);

def named:
  gsub("\r"; "") | gsub("<!--[\\s\\S]*?-->"; "") | short_refs
  | reduce split("\n")[] as $raw ({code: false, section: false, found: []};
      ($raw | gsub("`[^`]*`"; "")) as $line
      | if $raw | test("^\\s*(?:```|~~~)") then .code |= not
        elif .code or ($raw | test("^\\s*>")) then .
        elif $line | test("^\\W*(?:blocked (?:by|on)|depends on|blockers?)\\W*$"; "i") then .section = true
        elif $line | test("^\\s*(?:#{1,6}\\s|\\*\\*[^#])") then .section = false
        else . end
      | if .code or ($raw | test("^\\s*>")) then .
        else
          .found += [$line | ascii_downcase  # not the flag "i": a look-behind does not allow it
            | scan("(?<![\\w-])(?<!not )(?<!no longer )(?:blocked (?:by|on)|depends on)[*_:\\s]*(?:issues?\\s+)?(" + refs + ")")[0]
            | numbers[]]
          | if .section | not then .
            elif $line | test("^\\s*(?:[-*+]|\\d+[.)])\\s+(?:\\[[ x]\\]\\s*)?(?!\\W*(?:none|nothing|n/a)\\b)"; "i")
            then .found += ($line | first_refs)
            elif $line | test("^\\W*#\\d") then .found += ($line | first_refs)
            else . end
        end)
  | .found;

[.[] | . // "" | named[]] | unique[]
