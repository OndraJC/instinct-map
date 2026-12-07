// The backend on 127.0.0.1:8770, with no token: on this PC tile-origin/run.sh (or android/'s dev server) for the
// simulator; on the watch the Android companion (android/, build.sh -m), which Garmin Connect reaches on the same
// phone over plain HTTP. build.sh -c builds against your deployed backend instead (INSTINCT_API_BASE), with a
// generated file in place of this one.
const API_BASE = "http://127.0.0.1:8770";
const API_HEADERS = {};
