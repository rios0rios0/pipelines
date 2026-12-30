# Read the event stream of one `flutter test` run whose suites may each hold
# several test files (split.sh writes their entry files), give every test file
# its own suite back, and say how each file ended.
#
#   jq -nRr --arg root <pwd> --rawfile plan <plan> --argjson base <id> \
#     -f split-events.jq < test-events.json
#
# `plan` holds `<entry file>\t<test file>` per test file, both relative to
# `root`; a file that runs alone is its own entry. `base` is added to every id,
# so two streams can be joined. One tab-separated record per line comes out:
#
#   E <file> <event>    an event, as the file would have produced it alone: its
#                       own path as the suite, its tests under their own names
#   T <file> <JSON>     what a failed test printed and threw, or how a process
#                       died, for the log
#   V <verdict> <file>  how the file ended:
#                         passed   every test it holds ran, and none failed
#                         failed   it ran to its end beside other files, and a
#                                  test failed: it has a second run, alone
#                         unloaded its process could not be loaded, by its fault
#                                  or another file's: it has a second run, too
#                         alone    it failed in a process of its own
#                         broken   it never reached its end
#   D <file> <file>...  a process that did not end well, with its files
#   R <success> <id>    the stream's own verdict (`true`, `false`, or `none`
#                       when it stops before its `done` event), and the first
#                       id above every one used
#
# A PROCESS THAT DIED IS NEVER A FAILED TEST. The tester can be killed in the
# last test of its last file, where every test has been counted and one of them
# failed -- exactly what an ordinary failure looks like. So every entry file ends
# with a `tearDownAll` of its own, which package:test runs last, whatever failed
# before it: a process whose `(tearDownAll)` did not succeed is `D`, and so is
# one whose test count does not add up. split.sh fails the job on any `D`.
#
# A PROCESS THAT COULD NOT BE LOADED did not die: one of its files does not
# compile, or threw while declaring its tests, and the others never had a turn.
# That is told by what only such a failure carries -- the compiler's verdict, or
# the entry file's own frame in the stack -- and any other failure to load, a
# tester killed meanwhile included, is `D`.

#
# AN ERROR CAN ARRIVE AFTER ITS TEST HAS ENDED: a timer that test left behind
# throws while a later file runs. Alone, the process often ends before the timer
# fires. It fails the file it belongs to, which then has its second run.

def fixture: test("(^| )\\((setUpAll|tearDownAll)\\)$");

# A test's or a group's name without the group its file was put in.
def own($file): if . == $file then "" elif startswith($file + " ") then .[($file | length) + 1:] else . end;

def uri($file): "file://" + $root + "/" + ($file | split("/") | map(@uri) | join("/"));

# An event of a test in a shared process, as its own file would have had it.
def rehome($sid; $file):
  .suiteID = $sid
  | .name |= own($file)
  | if has("root_url") then
      if .url == uri($file) then del(.root_url, .root_line, .root_column)
      else .root_url = uri($file) | .root_line = null | .root_column = null end
    else . end;

def shift_ids:
  if .suite then .suite.id += $base else . end
  | if .group then .group |= (.id += $base | .suiteID += $base | if .parentID then .parentID += $base else . end) else . end
  | if .test then .test |= (.id += $base | .suiteID += $base | .groupIDs |= map(. + $base)) else . end
  | if .testID then .testID += $base else . end;

def record($file): "E\t\($file)\t\(shift_ids | tojson)";
def add($text): .out += [$text];
def note($sid; $text): .notes["\($sid)"] += [$text];

def on_suite:
  .event as $e | ($e.suite.path | ltrimstr($root + "/")) as $path
  | "\($e.suite.id)" as $sid
  | .entry[$sid] = $path
  | if .files[$path] == [$path] then
      .home[$sid] = $path | .suite_of[$path] = $e.suite.id | add($e | record($path))
    else . end;

def on_group:
  .event as $e | $e.group as $g | "\($g.suiteID)" as $sid | .files[.entry[$sid] // ""] as $members
  | if $g.parentID == null then .expected[$sid] = $g.testCount | .root["\($g.id)"] = true else . end
  | .size["\($g.id)"] = $g.testCount
  | if .home[$sid] then
      (if $g.parentID == null then .count[.home[$sid]] = $g.testCount else . end)
      | add($e | record($members[0]))
    elif $g.parentID == null then .
    elif .root["\($g.parentID)"] and ($members | index([$g.name])) then
      # The group a file was put in becomes that file's suite and its root group.
      .owner["\($g.id)"] = $g.id | .file["\($g.id)"] = $g.name
      | .suite_of[$g.name] = $g.id | .count[$g.name] = $g.testCount
      | add({suite: {id: $g.id, platform: "vm", path: ($root + "/" + $g.name)}, type: "suite", time: $e.time} | record($g.name))
      | add($e | .group |= (.suiteID = $g.id | .parentID = null | .name = "" | .line = null | .column = null | .url = null
          | del(.root_url, .root_line, .root_column)) | record($g.name))
    else
      .owner["\($g.parentID)"] as $home | .file["\($home)"] as $file
      | if $file == null then note($g.suiteID; "unexpected group \($g.name)") | .lost[$sid] = true
        else .owner["\($g.id)"] = $home | add($e | .group |= rehome($home; $file) | record($file)) end
    end;

def on_test:
  .event as $e | $e.test as $t | "\($t.suiteID)" as $sid
  | (if .home[$sid] then .home[$sid] elif ($t.groupIDs | length) > 1 then .file["\(.owner["\($t.groupIDs[1])"])"] else null end) as $file
  | .running["\($t.id)"] = {file: $file, sid: $sid, name: $t.name, group: ($t.groupIDs | last), root: ($t.groupIDs | length == 1), said: []}
  | if .home[$sid] then add($e | record($file))
    elif $file then .suite_of[$file] as $id
      | add($e | .test |= (rehome($id; $file) | .groupIDs |= .[1:]) | record($file))
    else . end;

def on_late($t):
  .event as $e
  | if $t.file == null then .lost[$t.sid] = true | note($t.sid; "\($e.error)\n\($e.stackTrace)")
    else .failed[$t.file] = true | add($e | record($t.file))
      | add("T\t\($t.file)\t\({name: "\($t.name) (after it had ended)", said: "\($e.error)\n\($e.stackTrace)"} | tojson)") end;

def on_output($text):
  .event as $e | "\($e.testID)" as $id | .running[$id] as $t
  | if $t == null then (if $e.type == "error" and .ended[$id] then on_late(.ended[$id]) else . end)
    elif $t.file then (if $t.group == null then note($t.sid; $text) else . end) | .running[$id].said += [$text] | add($e | record($t.file))
    else note($t.sid; $text) end;

def on_done:
  .event as $e | "\($e.testID)" as $id | .running[$id] as $t | ($e.result == "success") as $ok
  | del(.running[$id])
  | if $t == null then . else
      .ended[$id] = {file: $t.file, sid: $t.sid, name: (if $t.file then $t.name | own($t.file) else $t.name end)}
      | ($t.name | fixture) as $fixture
      | if $t.file == null or $t.group == null then
          # The `loading` test, or a fixture of the process itself.
          (if $t.group == null then .loaded[$t.sid] = $ok
           elif $ok and ($t.name == "(tearDownAll)") then .closed[$t.sid] = true
           elif $ok then . else .lost[$t.sid] = true end)
        elif $fixture then
          if $ok then . else .failed[$t.file] = true
            # The tests of a group whose `setUpAll` failed never start.
            | if $t.name | endswith("(setUpAll)") then .excused[$t.file] += .size["\($t.group)"] else . end end
        else .ran[$t.file] += 1 | if $ok then . else .failed[$t.file] = true end end
      | if $ok or $t.file == null then . else add("T\t\($t.file)\t\({name: ($t.name | own($t.file)), said: ($t.said | join("\n"))} | tojson)") end
      | if $t.file then add($e | record($t.file)) else . end
    end;

def step:
  .out = []
  | (.event.type // "") as $type
  | (.event | [.suite.id?, .group.id?, .test.id?] | map(numbers) | max) as $id
  | (if $id then .top = ([.top, $id] | max) else . end)
  | if $type == "suite" then on_suite
    elif $type == "group" then on_group
    elif $type == "testStart" then on_test
    elif $type == "testDone" then on_done
    elif $type == "print" then on_output(.event.message)
    elif $type == "error" then on_output("\(.event.error)\n\(.event.stackTrace)")
    elif $type == "done" then .success = .event.success
    else . end;

def unloaded($entry):
  any(.[]; contains("Compilation failed for testPath=") or (split("\n") | any(contains($entry) and test("\\s\\d+:\\d+\\s+main$"))));

def complete($file): (.ran[$file] // 0) + (.excused[$file] // 0) >= (.count[$file] // 0);

# What a file that never ended leaves in the reports: a failed test of its own.
def unfinished($file; $why; $id):
  (if .suite_of[$file] then empty else {suite: {id: $id, platform: "vm", path: ($root + "/" + $file)}, type: "suite", time: 0} end),
  {test: {id: ($id + 1), name: "loading \($root)/\($file)", suiteID: (.suite_of[$file] // $id), groupIDs: [],
          metadata: {skip: false, skipReason: null}, line: null, column: null, url: null}, type: "testStart", time: 0},
  {testID: ($id + 1), error: $why, stackTrace: "", isFailure: false, type: "error", time: 0},
  {testID: ($id + 1), result: "error", skipped: false, hidden: false, type: "testDone", time: 0};

def finish:
  . as $s
  | ([.entry | to_entries[] | {(.value): .key}] | add // {}) as $sids
  | reduce ($s.files | to_entries[]) as $process ({id: ($s.top + 1), out: []};
      $process.key as $entry | $process.value as $members | ($sids[$entry] // "none") as $sid
      | ($members != [$entry]) as $shared
      | ($s.loaded[$sid] != true or $s.lost[$sid]
         or ($shared and $s.expected[$sid] != null
             and ($s.closed[$sid] != true or $s.expected[$sid] != ([$members[] | $s.count[.] // 0] | add)))
         or any($members[]; . as $f | $s | complete($f) | not)) as $dead
      | ($dead and $s.loaded[$sid] == false and ($s.notes[$sid] // [] | unloaded($entry))) as $unloaded
      | (if $dead and ($unloaded | not) then .out += ["D\t" + ($members | join("\t"))] else . end)
      | ($s.notes[$sid] // [] | join("\n") | split($root + "/" + $entry) | join("this process")
         | split("\n") | map(select(contains($entry) | not)) | join("\n")) as $notes
      | "the process that ran \($members | join(", ")) \(if $unloaded then "could not be loaded" else "did not reach its end" end)\(if $notes == "" then "" else ":\n" + $notes end)" as $why
      | (if $dead and ($shared or ($unloaded | not)) then .out += ["T\t\(if $unloaded then $members[0] else $members | join(", ") end)\t\({name: "(did not finish)", said: $why} | tojson)"] else . end)
      | reduce $members[] as $file (.;
          ($dead and ($s.failed[$file] or ($s | complete($file) | not) or $s.count[$file] == null)) as $broken
          | if $unloaded and ($shared | not) then .out += ["V\talone\t\($file)"]
            elif $broken then
              .id as $id
              | .out += [$s | unfinished($file; $why; $id) | record($file)]
              | .out += ["V\t\(if $unloaded then "unloaded" else "broken" end)\t\($file)"]
              | .id += 2
            elif $s.failed[$file] then .out += ["V\t\(if $shared then "failed" else "alone" end)\t\($file)"]
            else .out += ["V\tpassed\t\($file)"] end))
  | .out[], "R\t\(if $s.success == null then "none" else $s.success end)\t\(.id + $base)";

($plan | split("\n") | map(select(. != "") | split("\t"))
  | reduce .[] as [$entry, $file] ({}; .[$entry] += [$file])) as $files
| foreach ((inputs | select(startswith("{")) | try fromjson catch empty | select(type == "object")), null) as $event
    ({files: $files, entry: {}, home: {}, root: {}, expected: {}, size: {}, owner: {}, file: {}, suite_of: {}, count: {}, ran: {}, excused: {},
      failed: {}, running: {}, ended: {}, loaded: {}, closed: {}, lost: {}, notes: {}, success: null, top: -1, out: []};
     if $event == null then .out = [] | .last = true else .event = $event | step end;
     if .last then finish else .out[] end)
