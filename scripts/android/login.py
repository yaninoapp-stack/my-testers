"""Types this tester's own login into the focused field, from the job's secrets.
Usage: python3 scripts/android/login.py email | password

The workflow fills LOGIN_EMAIL / LOGIN_PASSWORD from this persona's own secrets
only; scripts/android/run_agent.sh moves them into the file named by LOGIN_FILE
(outside what the agent may read) and removes them from the agent's environment.
The agent never sees them: this script prints neither, and the action log gets a
placeholder instead of the typed text, so the value is not in the trace, the
report or the encrypted results either."""
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from type import prepare_lines, quote_adb_text  # noqa: E402

FIELDS = {"email": "LOGIN_EMAIL", "password": "LOGIN_PASSWORD"}


def read_login():
    """LOGIN_EMAIL / LOGIN_PASSWORD from LOGIN_FILE (KEY=value lines), else the environment."""
    values = {k: os.environ.get(k, "") for k in FIELDS.values()}
    path = os.environ.get("LOGIN_FILE")
    if path:
        try:
            with open(path, encoding="utf-8") as f:
                for raw in f:
                    key, sep, val = raw.rstrip("\n").partition("=")
                    if sep and key in values:
                        values[key] = val
        except OSError:
            pass
    return values


def main(argv):
    if len(argv) != 2 or argv[1] not in FIELDS:
        print("usage: python3 scripts/android/login.py email | password")
        return 2
    field = argv[1]
    value = read_login()[FIELDS[field]]
    if not value:
        print(f"no {field} is set for this tester: report the login as blocked")
        return 1
    log = os.environ.get("ECR_ACTION_LOG")
    if log:
        try:
            with open(log, "a", encoding="utf-8") as f:
                f.write(f"0\ttype\t<{field}>\n")
        except OSError:
            pass
    env = dict(os.environ, ECR_SHIM_QUIET="1")
    for key in (*FIELDS.values(), "LOGIN_FILE"):  # adb does not need them
        env.pop(key, None)
    line = " ".join(prepare_lines(value))
    subprocess.run(["adb", "shell", "input", "keyevent", "KEYCODE_MOVE_END"], env=env)
    subprocess.run(["adb", "shell", "input", "keyevent", *(["67"] * 60)], env=env)
    subprocess.run(["adb", "shell", "input", "text", quote_adb_text(line)], env=env,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    print(f"typed your {field}: check the field on the next screenshot")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
