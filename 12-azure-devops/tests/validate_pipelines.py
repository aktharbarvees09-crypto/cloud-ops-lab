"""Check the Azure Pipelines YAML files against Microsoft's official schema.

The schema is service-schema.json from github.com/microsoft/azure-pipelines-vscode (the file the
VS Code extension uses). It knows every built-in task and its inputs, so a misspelt key, a wrong
input name or a misplaced block fails here before the pipeline ever reaches Azure DevOps.

usage: python tests/validate_pipelines.py <path-to-service-schema.json>
"""

import json
import re
import sys
from pathlib import Path

import jsonschema
import yaml
from jsonschema.exceptions import best_match

LAB = Path(__file__).resolve().parent.parent
FILES = [LAB / "azure-pipelines.yml", LAB / "pipelines/templates/deploy-slot.yml"]


class PipelineLoader(yaml.SafeLoader):
    """YAML 1.2 booleans, like Azure Pipelines: only true/false are booleans, so `on:` stays a key."""


PipelineLoader.yaml_implicit_resolvers = {
    first: [r for r in resolvers if r[0] != "tag:yaml.org,2002:bool"]
    for first, resolvers in yaml.SafeLoader.yaml_implicit_resolvers.items()
}
PipelineLoader.add_implicit_resolver(
    "tag:yaml.org,2002:bool", re.compile(r"^(?:true|True|TRUE|false|False|FALSE)$"), list("tTfF")
)


def task_steps(node, path=()):
    """Every step that uses a task (a mapping with a `task:` key), with its path in the document."""
    if isinstance(node, dict):
        if isinstance(node.get("task"), str):
            yield path, node
        for key, value in node.items():
            yield from task_steps(value, (*path, key))
    elif isinstance(node, list):
        for i, value in enumerate(node):
            yield from task_steps(value, (*path, i))


def task_errors(schema: dict, doc) -> list[str]:
    """Check each task step against the schema rules for that task only, for precise messages."""
    branches = []
    for branch in schema["definitions"]["task"]["anyOf"]:
        pattern = branch.get("properties", {}).get("task", {}).get("pattern")
        if pattern:
            branches.append((re.compile(pattern, re.IGNORECASE), branch))
    messages = []
    for path, step in task_steps(doc):
        where = "/".join(str(p) for p in path)
        branch = next((b for pattern, b in branches if pattern.match(step["task"])), None)
        if branch is None:
            messages.append(f"{where}: unknown task {step['task']}")
            continue
        validator = jsonschema.Draft7Validator({**branch, "definitions": schema["definitions"]})
        for err in validator.iter_errors(step):
            inner = "/".join(str(p) for p in err.absolute_path)
            messages.append(f"{where}/{inner} ({step['task']}): {err.message[:200]}")
    return messages


def main(schema_path: str) -> int:
    schema = json.loads(Path(schema_path).read_text(encoding="utf-8"))
    validator = jsonschema.Draft7Validator(schema)
    failed = False
    tasks = set()
    for path in FILES:
        name = path.relative_to(LAB)
        doc = yaml.load(path.read_text(encoding="utf-8"), Loader=PipelineLoader)  # a SafeLoader subclass
        tasks |= {step["task"] for _, step in task_steps(doc)}
        errors = list(validator.iter_errors(doc))
        if not errors:
            print(f"ok: {name} matches the Azure Pipelines schema")
            continue
        failed = True
        precise = task_errors(schema, doc)
        for message in precise or [best_match(errors).message[:300]]:
            print(f"FAIL: {name}: {message}")
    print(f"tasks used: {', '.join(sorted(tasks))}")
    return 1 if failed else 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
