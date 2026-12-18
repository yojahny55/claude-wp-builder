- **`bin/geo-scan.sh --start` polls for a scan the stream request outlived.** A slow
  scan kept running on the server after the 85 s stream was cut, and the script reported
  "did not complete" for a report that appeared a minute later. When the stream ends with
  neither a completion nor an `error` event it now polls the report endpoint (pauses of 10,
  20 and 30 s) for `GEO_SCAN_POLL_SECONDS` in total (default 240, `0` restores the old
  behaviour), accepts only a report newer than a stale one it is refreshing, and gives up with
  the same message plus the number of polls. Callers allow the command a 400000 ms timeout.
