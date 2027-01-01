# What is wrong with the way one service changes, one sentence a line; nothing when it may be used.
# $limit: the seconds one change may take.

if type != "object" or keys != ["deploymentConfiguration"] or (.deploymentConfiguration | type) != "object"
then "it may hold `deploymentConfiguration` and nothing else: the infrastructure code owns the rest of the service"
else .deploymentConfiguration
  | (if .strategy == "BLUE_GREEN" and ((.bakeTimeInMinutes | type) != "number" or .bakeTimeInMinutes < 0)
     then "BLUE_GREEN needs `bakeTimeInMinutes`" else empty end),
    (if (.strategy // "ROLLING") == "ROLLING"
        and ((.minimumHealthyPercent | type) != "number" or (.maximumPercent | type) != "number")
     then "ROLLING needs `minimumHealthyPercent` and `maximumPercent`" else empty end),
    (if (.strategy // "ROLLING" | IN("ROLLING", "BLUE_GREEN", "LINEAR", "CANARY")) | not
     then "`strategy` is not one that Amazon knows" else empty end),
    (if (.bakeTimeInMinutes | type) == "number" and .bakeTimeInMinutes * 60 >= $limit
     then "the bake time is not shorter than `service_timeout`, so the step would give up first" else empty end)
end
