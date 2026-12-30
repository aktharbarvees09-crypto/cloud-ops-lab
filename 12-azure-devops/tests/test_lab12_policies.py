"""Azure Policy tests: each rule blocks the resources it should and allows the rest.

The ARM template's own resources must pass every rule too, so the template and the policy
baseline cannot drift apart.
"""

import json
import re
from pathlib import Path

import pytest

from policy_eval import ALIASES, evaluate

LAB = Path(__file__).resolve().parent.parent
DEFINITIONS = {p.stem: json.loads(p.read_text()) for p in sorted((LAB / "policy/definitions").glob("*.json"))}
INITIATIVE = json.loads((LAB / "policy/initiative.json").read_text())
ASSIGNMENT = json.loads((LAB / "policy/assignment.parameters.json").read_text())


def resource(rtype, location="uaenorth", tags=None, **properties):
    return {
        "type": rtype,
        "location": location,
        "tags": {"CostCentre": "CC-1"} if tags is None else tags,
        "properties": properties,
    }


STORAGE = "Microsoft.Storage/storageAccounts"
SITE, SLOT = "Microsoft.Web/sites", "Microsoft.Web/sites/slots"
VM = "Microsoft.Compute/virtualMachines"
SECURE = {"allowBlobPublicAccess": False, "supportsHttpsTrafficOnly": True, "minimumTlsVersion": "TLS1_2"}


def size(name):
    return {"hardwareProfile": {"vmSize": name}}


CASES = [
    # (policy, resource, expected effect)
    ("lab12-allowed-locations", resource(SITE, "uaenorth"), None),
    ("lab12-allowed-locations", resource(SITE, "westeurope"), None),
    ("lab12-allowed-locations", resource(SITE, "eastus"), "Deny"),
    ("lab12-allowed-locations", resource("Microsoft.Network/dnsZones", "global"), None),
    ("lab12-require-tag", resource(SITE), None),
    ("lab12-require-tag", resource(SITE, tags={"Owner": "ops"}), "Deny"),
    ("lab12-require-tag", resource(SITE, tags={}), "Deny"),
    ("lab12-storage-secure", resource(STORAGE, **SECURE), None),
    ("lab12-storage-secure", resource(STORAGE, **{**SECURE, "allowBlobPublicAccess": True}), "Deny"),
    ("lab12-storage-secure", resource(STORAGE, **{**SECURE, "supportsHttpsTrafficOnly": False}), "Deny"),
    ("lab12-storage-secure", resource(STORAGE, **{**SECURE, "minimumTlsVersion": "TLS1_0"}), "Deny"),
    ("lab12-storage-secure", resource(STORAGE, supportsHttpsTrafficOnly=True), "Deny"),
    ("lab12-storage-secure", resource(SITE, allowBlobPublicAccess=True), None),
    ("lab12-webapp-https-only", resource(SITE, httpsOnly=True), None),
    ("lab12-webapp-https-only", resource(SITE, httpsOnly=False), "Deny"),
    ("lab12-webapp-https-only", resource(SITE), "Deny"),
    ("lab12-webapp-https-only", resource(SLOT, httpsOnly=False), "Deny"),
    ("lab12-webapp-https-only", resource(SLOT, httpsOnly=True), None),
    ("lab12-webapp-https-only", resource(STORAGE, httpsOnly=False), None),
    ("lab12-allowed-vm-sizes", resource(VM, **size("Standard_B2s")), None),
    ("lab12-allowed-vm-sizes", resource(VM, **size("Standard_E64s_v5")), "Deny"),
    ("lab12-allowed-vm-sizes", resource(SITE, **size("Standard_E64s_v5")), None),
]


@pytest.mark.parametrize(("policy", "res", "expected"), CASES)
def test_rule(policy, res, expected):
    assert evaluate(DEFINITIONS[policy], res) == expected


def test_audit_mode_reports_instead_of_blocking():
    bad = resource(SITE, "eastus")
    assert evaluate(DEFINITIONS["lab12-allowed-locations"], bad, {"effect": "Audit"}) == "Audit"
    assert evaluate(DEFINITIONS["lab12-allowed-locations"], bad, {"effect": "Disabled"}) is None


def test_assignment_parameters_are_applied():
    assigned = {name: spec["value"] for name, spec in ASSIGNMENT.items()}
    policy, site = DEFINITIONS["lab12-allowed-locations"], resource(SITE, "uaecentral")
    assert evaluate(policy, site, assigned) is None
    assert evaluate(policy, site, {**assigned, "allowedLocations": ["uaenorth"]}) == "Deny"


@pytest.mark.parametrize("name", sorted(DEFINITIONS))
def test_definition_is_well_formed(name):
    doc = DEFINITIONS[name]
    props = doc["properties"]
    assert doc["name"] == name
    assert props["policyType"] == "Custom" and props["mode"] in ("All", "Indexed")
    assert props["displayName"] and props["description"] and props["metadata"]["category"]
    effect = props["parameters"]["effect"]
    assert set(effect["allowedValues"]) == {"Deny", "Audit", "Disabled"} and effect["defaultValue"] == "Deny"
    rule_text = json.dumps(props["policyRule"])
    for param in props["parameters"]:
        assert f"parameters('{param}')" in rule_text, f"parameter {param} is never used"
    for alias in re.findall(r'"field": "(Microsoft\.[^"]+)"', rule_text):
        assert alias in ALIASES, f"unknown alias {alias}"


def test_initiative_covers_every_definition_with_valid_parameters():
    props = INITIATIVE["properties"]
    refs = props["policyDefinitions"]
    assert sorted(r["policyDefinitionId"].rsplit("/", 1)[1] for r in refs) == sorted(DEFINITIONS)
    for ref in refs:
        definition = DEFINITIONS[ref["policyDefinitionId"].rsplit("/", 1)[1]]["properties"]
        for name, mapping in ref["parameters"].items():
            assert name in definition["parameters"]
            used = re.fullmatch(r"\[parameters\('(\w+)'\)\]", mapping["value"]).group(1)
            assert used in props["parameters"]
    assert set(ASSIGNMENT) <= set(props["parameters"])


def arm_resources():
    """The ARM template's resources with parameters and variables filled in (a small subset of ARM)."""
    template = json.loads((LAB / "arm/azuredeploy.json").read_text())
    given = json.loads((LAB / "arm/azuredeploy.parameters.json").read_text())["parameters"]
    params = {k: v.get("defaultValue") for k, v in template["parameters"].items()}
    params.update({k: v["value"] for k, v in given.items()})

    def fill(value):
        if isinstance(value, dict):
            return {k: fill(v) for k, v in value.items()}
        if isinstance(value, list):
            return [fill(v) for v in value]
        if isinstance(value, str):
            match = re.fullmatch(r"\[(parameters|variables)\('(\w+)'\)\]", value)
            if match:
                source = params if match.group(1) == "parameters" else template["variables"]
                return fill(source[match.group(2)])
        return value

    return [fill(r) for r in template["resources"]]


def test_arm_template_resources_pass_the_whole_baseline():
    # Indexed-mode policies only look at resources with a location (diagnostic settings have none).
    checked = [r for r in arm_resources() if "location" in r]
    workspace, plan = "Microsoft.OperationalInsights/workspaces", "Microsoft.Web/serverfarms"
    assert {r["type"] for r in checked} == {workspace, plan, SITE, SLOT}
    for res in checked:
        for name, definition in DEFINITIONS.items():
            assert evaluate(definition, res) is None, f"{res['type']} is blocked by {name}"


def test_an_http_only_slot_in_the_template_would_be_blocked():
    slot = next(r for r in arm_resources() if r["type"] == SLOT)
    slot["properties"]["httpsOnly"] = False
    assert evaluate(DEFINITIONS["lab12-webapp-https-only"], slot) == "Deny"
