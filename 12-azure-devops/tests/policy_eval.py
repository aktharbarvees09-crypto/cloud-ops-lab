"""A small evaluator for the part of the Azure Policy rule language that the lab12 policies use.

Azure evaluates policies itself; this exists so CI can prove, without an Azure subscription, that
each rule blocks the resources it should and lets the others through. It supports: allOf, anyOf,
not; field, value; equals, notEquals, in, notIn, exists, like, notLike, contains, notContains,
containsKey; and the template functions parameters() and concat().
Comparisons ignore case, as Azure Policy does.
"""

import fnmatch
import re

# Alias -> where the property lives in a resource body (the same mapping Azure uses).
ALIASES = {
    "Microsoft.Storage/storageAccounts/allowBlobPublicAccess": "properties.allowBlobPublicAccess",
    "Microsoft.Storage/storageAccounts/supportsHttpsTrafficOnly": "properties.supportsHttpsTrafficOnly",
    "Microsoft.Storage/storageAccounts/minimumTlsVersion": "properties.minimumTlsVersion",
    "Microsoft.Web/sites/httpsOnly": "properties.httpsOnly",
    "Microsoft.Web/sites/slots/httpsOnly": "properties.httpsOnly",
    "Microsoft.Compute/virtualMachines/sku.name": "properties.hardwareProfile.vmSize",
}
TOP_LEVEL = {"type", "location", "name", "kind", "id"}
_TOKEN = re.compile(r"\s*(?:'((?:[^']|'')*)'|([A-Za-z]+)\s*\(|(\))|(,))")


class PolicyError(ValueError):
    pass


def resolve_parameters(definition: dict, assigned: dict | None = None) -> dict:
    """Default parameter values from the definition, overridden by the assignment's values."""
    values = {name: spec["defaultValue"] for name, spec in definition["parameters"].items() if "defaultValue" in spec}
    values.update(assigned or {})
    missing = set(definition["parameters"]) - set(values)
    if missing:
        raise PolicyError(f"no value for parameters: {sorted(missing)}")
    return values


def expression(value, params: dict):
    """Evaluate "[parameters('x')]" and "[concat(...)]"; other values are returned unchanged."""
    if not (isinstance(value, str) and value.startswith("[") and value.endswith("]")):
        return value
    text = value[1:-1]
    pos = 0

    def parse():
        nonlocal pos
        match = _TOKEN.match(text, pos)
        if not match:
            raise PolicyError(f"cannot parse expression {value!r}")
        pos = match.end()
        literal, func = match.group(1), match.group(2)
        if literal is not None:
            return literal.replace("''", "'")
        if not func:
            raise PolicyError(f"unexpected token in {value!r}")
        args = []
        while True:
            closing = _TOKEN.match(text, pos)
            if closing and closing.group(3):
                pos = closing.end()
                break
            args.append(parse())
            sep = _TOKEN.match(text, pos)
            if sep and sep.group(4):
                pos = sep.end()
        if func == "parameters":
            return params[args[0]]
        if func == "concat":
            return "".join(str(a) for a in args)
        raise PolicyError(f"function {func}() is not supported")

    result = parse()
    if text[pos:].strip():
        raise PolicyError(f"trailing text in {value!r}")
    return result


def field_value(resource: dict, field: str):
    """The value of a policy field: top-level properties, tags, or a known alias. None if missing."""
    if field in TOP_LEVEL:
        return resource.get(field)
    tag = re.fullmatch(r"tags\[['\"]?([^'\"\]]+)['\"]?\]|tags\.(.+)", field)
    if tag:
        name = tag.group(1) or tag.group(2)
        tags = resource.get("tags") or {}
        return next((v for k, v in tags.items() if k.lower() == name.lower()), None)
    if field == "tags":
        return resource.get("tags")
    if field not in ALIASES:
        raise PolicyError(f"unknown alias {field}: add it to ALIASES")
    node = resource
    for part in ALIASES[field].split("."):
        if not isinstance(node, dict) or part not in node:
            return None
        node = node[part]
    return node


def _text(value) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value).lower()


def condition(rule: dict, resource: dict, params: dict) -> bool:
    if "allOf" in rule:
        return all(condition(r, resource, params) for r in rule["allOf"])
    if "anyOf" in rule:
        return any(condition(r, resource, params) for r in rule["anyOf"])
    if "not" in rule:
        return not condition(rule["not"], resource, params)
    if "field" in rule:
        actual = field_value(resource, expression(rule["field"], params))
    elif "value" in rule:
        actual = expression(rule["value"], params)
    else:
        raise PolicyError(f"condition without field or value: {rule}")
    ops = [k for k in rule if k not in ("field", "value")]
    if len(ops) != 1:
        raise PolicyError(f"expected one operator in {rule}")
    op = ops[0]
    target = expression(rule[op], params)
    if op == "exists":
        return (actual is not None) == (_text(target) == "true")
    if op in ("equals", "notEquals"):
        same = actual is not None and _text(actual) == _text(target)
        return same if op == "equals" else not same
    if op in ("in", "notIn"):
        inside = actual is not None and _text(actual) in {_text(t) for t in target}
        return inside if op == "in" else not inside
    if op in ("like", "notLike"):
        hit = actual is not None and fnmatch.fnmatchcase(_text(actual), _text(target))
        return hit if op == "like" else not hit
    if op in ("contains", "notContains"):
        hit = actual is not None and _text(target) in _text(actual)
        return hit if op == "contains" else not hit
    if op == "containsKey":
        return isinstance(actual, dict) and any(k.lower() == _text(target) for k in actual)
    raise PolicyError(f"operator {op} is not supported")


def evaluate(definition: dict, resource: dict, assigned: dict | None = None):
    """The effect (for example "Deny") if the rule matches the resource, otherwise None."""
    props = definition["properties"]
    params = resolve_parameters(props, assigned)
    rule = props["policyRule"]
    if not condition(rule["if"], resource, params):
        return None
    effect = expression(rule["then"]["effect"], params)
    return None if _text(effect) == "disabled" else effect
