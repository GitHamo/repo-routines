# Which open issues can be picked, in which order, and why the others cannot. Changes nothing and asks
# nothing: scripts/pick-issue.sh collects the input and says what came out.
#
# Input: { issues: [open issues as the REST API gives them],
#          blockers: { "NUMBER": [{id, url}] }     open blockers, from GitHub's blocking links
#          pull_requests: { "NUMBER": PR }         the open pull request for an issue
#          parents: [NUMBER]                       issues with open sub-issues
#          postponed: { "NUMBER": HANDLED } }      ready issues the owner postponed; true = scripts/fill-todo.sh dealt with it
# $labels: the config's labels. $given: the number of the only issue that may be picked, or "". It needs no size;
# $large_too: it may also have size L.
#
# Output: { candidates: [{number, why}] in the order to pick them,
#           left_out: [{number, reasons: []}],     ready issues only, and the given one
#           not_ready: COUNT, circles: [[NUMBER]] }
#
# Order: Todo, size, bug, number of issues waiting behind at any depth, age. The first three make
# the rank. A blocker takes the best rank of the issues waiting behind it that only wait for a blocker.
# Todo is what is to be done next, so it goes further: a ready issue with that status gives its blockers
# the same rank, also when it cannot be picked itself (size L, a question, human work). A duplicate, wontfix
# or an issue in a circle lifts nothing. A blocker that is in Todo itself stays there, and still takes the better
# size and bug of what waits behind it: else the small issues that keep coming into Todo would always go first.
#
# Todo is GitHub's own issue status, no label. A postponed issue is on hold, unless the owner gave it that status after
# scripts/fill-todo.sh had dealt with the postponement.

. as $in
| [.issues[] | {key: (.id | tostring), value: .number}] | from_entries as $number_of
# Links use the id: a blocker can be in another repository, where numbers mean other issues.
| ($in.blockers | map_values(map($number_of[.id | tostring] // empty))) as $blocked_by
| (reduce ($blocked_by | to_entries[]) as $e ({}; reduce $e.value[] as $b (.; .[$b | tostring] += [$e.key | tonumber]))) as $blocks

# Every issue that waits behind issue $n, at any depth. Contains $n when it is part of a circle.
| def behind($n):
    {seen: {}, todo: ($blocks[$n | tostring] // [])}
    | until(.todo == []; .todo[0] as $next | .todo |= .[1:]
        | if .seen[$next | tostring] then . else .seen[$next | tostring] = true | .todo += ($blocks[$next | tostring] // []) end)
    | .seen | keys | map(tonumber);
  def list: map("#\(.)") | join(", ");
  def plural($one; $many): if . == 1 then "1 \($one)" else "\(.) \($many)" end;

  ($in.issues | map({key: (.number | tostring), value: behind(.number)}) | from_entries) as $behind
| [$in.issues[] | .number as $n | $behind[$n | tostring]
    | select(index($n)) | map(select(. as $other | $behind[$other | tostring] | index($n))) | sort] | unique as $circles

| $in.issues
| map(.number as $n | [.labels[].name | ascii_downcase] as $has
    | def labelled($key): $labels[$key] // "" | ascii_downcase | . != "" and (. as $name | $has | index([$name]) != null);
      (if labelled("size_l") then "L" elif labelled("size_m") then "M" elif labelled("size_s") then "S" else null end) as $size
    | ($in.blockers[$n | tostring] // []) as $blockers
    | ([$circles[] | select(index($n))][0]) as $circle
    | ((.status.name? // "") | ascii_downcase == "todo") as $todo
    | (($in.postponed // {})[$n | tostring] as $handled | $given != ($n | tostring) and $handled != null and (($todo and $handled) | not)) as $on_hold
    | {number: $n, created_at, size: $size, bug: labelled("type_bug"), todo: $todo, on_hold: $on_hold, ready: labelled("ready"),
       waiting: ($behind[$n | tostring] | length),
       blocked_reasons: (if $circle then ["these issues block each other in a circle: \($circle | list)"]
         elif $blockers != [] then ["blocked by \($blockers | map(if $number_of[.id | tostring] then "#\($number_of[.id | tostring])" else .url end) | join(", "))"]
         else [] end),
       in_circle: ($circle != null), dropped: (labelled("duplicate") or labelled("wontfix")),
       other_reasons: [
         (if labelled("ready") then empty else "not ready" end),
         (if labelled("needs_decision") then "a question waits for the owner" else empty end),
         (if $on_hold then "the owner postponed it" else empty end),
         (if labelled("ready_for_human") then "a human does this work" else empty end),
         (if labelled("planning_map") then "it is a planning map" else empty end),
         (if $in.parents | index($n) then "it has open sub-issues" else empty end),
         ($in.pull_requests[$n | tostring] // empty | "pull request #\(.) is open for it"),
         (if labelled("in_progress") then "it is already claimed" else empty end),
         (if labelled("duplicate") then "it is a duplicate" else empty end),
         (if labelled("wontfix") then "it will not be done" else empty end),
         (if $given == ($n | tostring) and ($large_too or $size != "L") then empty elif $size == null then "it has no size yet" elif $size == "L" then "size L is too large" else empty end)]}
    | .rank = [(if .todo then 0 else 1 end), ({S: 0, M: 1, L: 2}[.size // "L"]), (if .bug then 0 else 1 end)])
| . as $all
| (map({key: (.number | tostring), value: .}) | from_entries) as $issue
| map(select($given == "" or (.number | tostring) == $given)) as $asked
| {candidates: [$asked[] | select(.blocked_reasons == [] and .other_reasons == [])
      | .number as $n
      | [$behind[$n | tostring][] | $issue[tostring] | select(.in_circle | not)] as $waiting
      | .rank[0] as $queue
      | ($waiting | map(select(.other_reasons == []) | .rank[0] = ([.rank[0], $queue] | min)) | min_by([.rank, .number])) as $best
      | ($waiting | map(select(.todo and .ready and (.dropped or .on_hold | not)).number) | min) as $first
      | if $best and $best.rank < .rank then . + {rank: $best.rank, ranks_as: $best.number} else . end
      | if $first and .rank[0] == 1 then .rank[0] = 0 | .first_through = $first else . end]
    | sort_by([.rank, -.waiting, .created_at, .number])
    | map({number, why: ([(if .todo then "in Todo" else empty end), (if .size then "size \(.size)" else "no size" end),
          (if .bug then "bug" else empty end), (.waiting | plural("issue waits behind it"; "issues wait behind it")),
          (if .ranks_as then "ranks as #\(.ranks_as)" else empty end),
          (if .first_through then "goes first for #\(.first_through) in Todo" else empty end)] | join(", "))}),
   left_out: [$asked[] | select((.ready or $given != "") and (.blocked_reasons + .other_reasons) != []) | {number, reasons: (.blocked_reasons + .other_reasons)}] | sort_by(.number),
   not_ready: ($all | map(select(.ready | not)) | length),
   $circles}
