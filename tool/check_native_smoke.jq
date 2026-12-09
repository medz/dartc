# Match the successful executions to the exact suite paths and test names.
INDEX(.[] | select(.type == "suite") | .suite; .id) as $suites
| INDEX(.[] | select(.type == "testStart") | .test; .id) as $tests
| [
    .[]
    | select(.type == "testDone" and .hidden == false and .skipped == false and .result == "success")
    | $tests[(.testID | tostring)] as $test
    | [$suites[($test.suiteID | tostring)].path, $test.name]
  ] as $passed
| [$expected | to_entries[] | .key as $path | .value[] | [$path, .]] as $wanted
| if ($wanted | length) > 0 and ($passed | sort) == ($wanted | sort)
  then $passed[] | "Linked and ran \(.[1]) [\(.[0])]"
  else error("Expected native cases \($wanted); verified \($passed)")
  end
