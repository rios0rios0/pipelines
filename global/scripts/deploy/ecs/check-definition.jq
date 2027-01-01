# What is wrong with one task definition, one sentence a line; nothing when it may be registered.
# No sentence carries a value of the file: a value here may be the secret that does not belong in it.
#
# $plain: the names a project declared harmless although they look like a secret's.

def looks_secret:
  ascii_upcase
  | test("SECRET|PASSWORD|PASSWD|TOKEN|CREDENTIAL|PRIVATE|API_?KEY|ACCESS_?KEY|DATABASE_URL|(^|_)DSN(_|$)|_KEY$");
def has_password: test("://[^/@\\s:]*:[^/@\\s]+@");
def by_digest: test("@sha256:[0-9a-f]{64}$");
def name_or_number($i): if (.name | type) == "string" then .name else "number \($i + 1)" end;

if type != "object" then "it is not one JSON object"
else
  (if (.family | type) != "string" or .family == "" then "it has no `family`" else empty end),
  (if (.containerDefinitions | type) != "array" or (.containerDefinitions | length) == 0
   then "it has no `containerDefinitions`" else empty end),
  (if [.containerDefinitions[]?.image?] | index("<IMAGE>") == null
   then "no container has the image \"<IMAGE>\", so the new version would not be in it" else empty end),
  (if ([.. | strings | select(contains("<IMAGE>"))] | length)
      != ([.containerDefinitions[]?.image? | select(. == "<IMAGE>")] | length)
   then "<IMAGE> may only be the whole `image` of a container" else empty end),
  # A mark such as <OPEN>: somebody meant to fill it in. As a value it would reach the program.
  (. as $all | paths(strings) as $path
   | ($all | getpath($path)) as $value
   | select($value != "<IMAGE>" and ($value | test("^<[A-Z][A-Z0-9_ -]*>$")))
   | ($all | getpath($path[:-1]) | if type == "object" and ((.name? | type) == "string") then .name else ($path | map(tostring) | join(".")) end) as $where
   | "\($where) still has the mark \($value): fill it in"),
  (.containerDefinitions // [] | to_entries[] | .key as $i | .value | name_or_number($i) as $container
   | (if (.image | type) != "string" or (.image != "<IMAGE>" and (.image | by_digest | not))
      then "container \($container): an image that is not <IMAGE> must be named by its digest (@sha256:...)"
      else empty end),
     (if has("stopTimeout") and ((.stopTimeout | type) != "number" or .stopTimeout > 120)
      then "container \($container): `stopTimeout` is more than 120 seconds, the most Fargate waits" else empty end),
     (.environment // [] | .[]
      | (.name | tostring) as $name
      | if ($name | looks_secret) and (($plain | index($name)) == null)
        then "container \($container): \($name) looks like a secret and stands in `environment`. Name it under `secrets`, or list it in `plain_names` when it is harmless"
        elif (.value | tostring | has_password)
        then "container \($container): the value of \($name) has a password in an address. Name it under `secrets`"
        else empty end),
     (if [.command?, .entryPoint?, .healthCheck?.command? | arrays[] | tostring | has_password] | any
      then "container \($container): its command has a password in an address" else empty end),
     (.secrets // [] | .[]
      | if (.valueFrom | type) == "string" and (.valueFrom | test("^(arn:[^\\s]+|/?[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*)$"))
        then empty
        else "container \($container): the secret \(.name) has no reference in `valueFrom` (a parameter's name or an ARN)" end))
end
