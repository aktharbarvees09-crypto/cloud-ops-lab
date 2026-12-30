"""Check that every `az` command and --flag in the lab's shell scripts exists.

The scripts need a real Azure subscription or Azure DevOps organisation to run, so CI cannot run
them. Instead, for each `az ...` call this asks the Azure CLI for that command's --help and checks
the command exists and accepts every long flag the script passes. A typo in a command or flag
fails here instead of halfway through a deployment.

usage: python tests/check_az_flags.py            (needs az, and: az extension add --name azure-devops)
       python tests/check_az_flags.py --list     (only print what would be checked)
"""

import re
import subprocess
import sys
from pathlib import Path

LAB = Path(__file__).resolve().parent.parent
SCRIPTS = [LAB / "pipelines/branch_policies.sh", LAB / "policy/deploy_policies.sh"]


def split_substitutions(line: str) -> list[str]:
    """Pull every $(...) out of a line, innermost first, so each command can be read on its own."""
    commands = []
    pattern = re.compile(r"\$\(([^()]*)\)")
    while True:
        match = pattern.search(line)
        if not match:
            break
        commands.append(match.group(1))
        line = line[: match.start()] + "SUBST" + line[match.end() :]
    return [*commands, line]


def az_calls(script: Path) -> list[tuple[int, list[str], list[str]]]:
    """(line number, command words, long flags) for every az call in a script."""
    text = script.read_text().replace("\\\n", " ")  # join continued lines
    calls = []
    for number, line in enumerate(text.splitlines(), 1):
        if line.lstrip().startswith("#"):
            continue
        for command in split_substitutions(line):
            for match in re.finditer(r"(?:^|[\s(\"])az\s+([^|;&]*)", command):
                tokens = match.group(1).split()
                words = []
                for token in tokens:
                    if not re.fullmatch(r"[a-z][a-z0-9-]*", token):
                        break
                    words.append(token)
                flags = sorted({t.split("=")[0] for t in tokens if re.fullmatch(r"--[a-z][a-z0-9-]*(=.*)?", t)})
                calls.append((number, words, flags))
    return calls


def main(list_only: bool) -> int:
    failed = 0
    checked = 0
    for script in SCRIPTS:
        for number, words, flags in az_calls(script):
            where = f"{script.relative_to(LAB)}:{number}"
            if list_only:
                print(f"{where}: az {' '.join(words)} {' '.join(flags)}")
                continue
            result = subprocess.run(["az", *words, "--help"], capture_output=True, text=True, check=False)
            help_text = result.stdout + result.stderr
            if result.returncode != 0 or "Command" not in help_text:
                print(f"FAIL: {where}: `az {' '.join(words)}` is not an az command")
                failed += 1
                continue
            missing = [f for f in flags if not re.search(rf"(?<![\w-]){re.escape(f)}(?![\w-])", help_text)]
            checked += 1
            if missing:
                print(f"FAIL: {where}: az {' '.join(words)} does not accept {', '.join(missing)}")
                failed += 1
            else:
                print(f"ok: az {' '.join(words)} ({len(flags)} flags)")
    if not list_only:
        print(f"{checked} az commands checked, {failed} problems")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main("--list" in sys.argv))
