"""Finds X-ray files that are missing, left over, not in the form of xray.schema.json or older than their script.

run.py calls this for tests/run.sh --checks. Python has no check for a JSON schema of its own, so this does the part of it that
xray.schema.json uses, and stops at a word that it does not know.
"""
import glob
import json
import os
import re

TYPES = {"object": dict, "array": list, "string": str, "boolean": bool}
# These only tell something to a reader.
TEXT_WORDS = {"description", "default"}
KNOWN_WORDS = {"$ref", "type", "required", "additionalProperties", "properties", "items", "minItems", "enum", "const", "pattern"}
# The line with the version in a .sh and in a .ps1 script.
VERSION_LINE = re.compile(r"^(?:version=|\$scriptVersion = )'([^']+)'$", re.M)
SHARED_VERSION_LINE = re.compile(r"^# Version: (\S+)$", re.M)


def schema_faults(value, rule, rules, place):
    """What in value does not follow rule. rules are the $defs of the schema, and place says where value is in the file."""
    if unknown := set(rule) - KNOWN_WORDS - TEXT_WORDS:
        raise ValueError(f"tests/lib/xray.py cannot check {', '.join(sorted(unknown))} of xray.schema.json yet.")
    if "$ref" in rule:
        return schema_faults(value, rules[rule["$ref"].removeprefix("#/$defs/")], rules, place)
    if "type" in rule and not isinstance(value, TYPES[rule["type"]]):
        return [f"{place} must be of the type {rule['type']}"]
    if "const" in rule and value != rule["const"]:
        return [f"{place} must be {rule['const']}"]
    if "enum" in rule and value not in rule["enum"]:
        return [f"{place} must be one of: {', '.join(rule['enum'])}"]
    faults = []
    if isinstance(value, str):
        if not value.strip():
            faults.append(f"{place} is empty")
        elif "pattern" in rule and not re.search(rule["pattern"], value):
            faults.append(f"{place} has a wrong form: {value}")
    elif isinstance(value, list):
        if len(value) < rule.get("minItems", 0):
            faults.append(f"{place} is empty")
        for number, item in enumerate(value, 1):
            faults += schema_faults(item, rule["items"], rules, f"{place} {number}")
    elif isinstance(value, dict):
        faults += [f"{place} has no {name}" for name in rule.get("required", []) if name not in value]
        for name, item in value.items():
            # The rule for a field without a name in the schema. False means that there may be none.
            item_rule = rule.get("properties", {}).get(name, rule["additionalProperties"])
            if item_rule is False:
                faults.append(f"{place} has an unknown field: {name}")
            else:
                faults += schema_faults(item, item_rule, rules, f"{place} > {name}")
    return faults


def option_choices(options):
    """The choices of each option by flag. An option that takes no fixed choices has none."""
    choices = {}
    for option in options:
        choices.setdefault(option["flag"], set()).update(option.get("choices", []))
    return choices


def option_faults(value, choices, owner):
    """What in the options of an X-ray is wrong, at any depth. owner says whose options these are, for the text."""
    if isinstance(value, list):
        return [fault for item in value for fault in option_faults(item, choices, owner)]
    if not isinstance(value, dict):
        return []
    place = value.get("title") or value.get("path") or value.get("name") or value.get("note") or "An entry"
    faults, conditions = [], value.get("onlyWith", []) + value.get("notWith", [])
    for entry in value.get("flags", []) + conditions:
        flag, _, choice = entry.partition("=")
        if flag not in choices:
            faults.append(f"{place}: {flag} is not an option of {owner} in options.json")
        elif choice and choice not in choices[flag]:
            faults.append(f"{place}: {choice} is not one of the choices of {flag} in options.json")
    both = {entry.partition("=")[0] for entry in conditions} & set(value.get("flags", []))
    faults += [f"{place}: {flag} is in flags and also in onlyWith or notWith. Take it out of flags" for flag in sorted(both)]
    faults += [f"{place}: {entry} is in onlyWith and in notWith"
               for entry in sorted(set(value.get("onlyWith", [])) & set(value.get("notWith", [])))]
    if value.get("otherwise", "asked") != "asked" and "onlyWith" not in value:
        faults.append(f"{place}: otherwise needs onlyWith, unless it is asked")
    if "withDefaults" in value and value.get("otherwise") != "asked":
        faults.append(f"{place}: withDefaults needs \"otherwise\": \"asked\"")
    return faults + [fault for item in value.values() for fault in option_faults(item, choices, owner)]


def system_option_faults(system_option, options):
    """Which values of systemOption are not the ones that the option takes."""
    option = next((option for option in options if option["flag"] == system_option["flag"]), None)
    if not option:
        return [f"systemOption: {system_option['flag']} is not an option of this script in options.json"]
    # An option with a version in its value has the names in the pattern of its check.
    patterns = "".join(check["pattern"] for check in option.get("checks", []))
    names = set(option.get("choices") or re.findall(r"[a-z]{2,}", patterns))
    return [f"systemOption: {name} is only in {'the X-ray' if name in system_option['values'] else 'options.json'}, "
            f"not in both, as a value of {option['flag']}" for name in sorted(names ^ system_option["values"].keys())]


def temporary_faults(steps):
    """Which files in the steps of one run are there only during the run, but have an entry that does not say so."""
    files = [file for step in steps for file in step.get("files", [])]
    marked, kept = set(), set()
    for file in files:
        path = file["path"].rstrip("/\\")
        if file.get("temporary"):
            marked.add(path)
        elif file["action"] == "create":
            kept.add(path)
    return [f"{file['path']} has an entry ({file['action']}) without \"temporary\": true, but it is there only during the run"
            for file in files if not file.get("temporary")
            and (file["path"].startswith(("/tmp/", "%TEMP%")) or file["path"].rstrip("/\\") in marked - kept)]


def script_faults(xray, script, script_file):
    """What in an X-ray does not fit its script and the entry of that in options.json."""
    faults = []
    if xray["script"] != script["id"]:
        faults.append(f"script must be {script['id']}, as in options.json and the file name")
    faults += option_faults(xray["runs"], option_choices(script["options"]), "this script")
    if "systemOption" in xray:
        faults += system_option_faults(xray["systemOption"], script["options"])
    found = VERSION_LINE.search(open(script_file, encoding="utf-8").read())
    version = found and found[1]
    if xray.get("scriptVersion") != version:
        faults.append(f"scriptVersion is {xray.get('scriptVersion')}, but the script has {version}. "
                      "Look at what changed in the script, correct the X-ray, and then set the version")
    for run in xray["runs"]:
        faults += temporary_faults(run["steps"])
    return faults


def shared_faults(shared, folder):
    """Which files in scripts/setup/shared are not in sharedVersions of shared.json with the version they have now."""
    faults, known = [], shared["sharedVersions"]
    versions = {}
    for name in os.listdir(folder):
        found = SHARED_VERSION_LINE.search(open(os.path.join(folder, name), encoding="utf-8").read())
        versions[name] = found and found[1]
    for name in sorted(known.keys() | versions.keys()):
        if name not in versions:
            faults.append(f"sharedVersions has {name}, which is no longer in scripts/setup/shared")
        elif known.get(name) != versions[name]:
            faults.append(f"sharedVersions has {known.get(name, 'no version')} for {name}, but the file has {versions[name]}")
    return [f"{text}. Look at what changed there, correct shared.json and the X-rays of the scripts that use the changed part, "
            "and then correct sharedVersions" for text in faults]


def find_faults(root):
    """Returns what is wrong, and the text for when nothing is."""
    rules = json.load(open(os.path.join(root, "xray.schema.json"), encoding="utf-8"))["$defs"]
    faults, options, files, needs_shared = [], [], set(), []

    def read(path, rule):
        """Returns the file when it follows the schema. If not, that is one or more faults."""
        files.add(path)
        try:
            xray = json.load(open(os.path.join(root, path), encoding="utf-8"))
        except FileNotFoundError:
            faults.append(f"{path} is missing. Each script in an options.json needs one")
            return None
        except ValueError as error:
            faults.append(f"{path} is not valid JSON: {error}")
            return None
        found = schema_faults(xray, rules[rule], rules, "The file")
        faults.extend(f"{path}: {text}" for text in found)
        return None if found else xray

    for options_file in sorted(glob.glob("scripts/**/options.json", root_dir=root, recursive=True)):
        folder = os.path.dirname(options_file)
        for script in json.load(open(os.path.join(root, options_file), encoding="utf-8"))["scripts"]:
            options += script["options"]
            path = f"{folder}/xray/{script['id']}.json"
            if xray := read(path, "script"):
                faults += [f"{path}: {text}" for text in script_faults(xray, script, os.path.join(root, script["path"]))]
                if xray.get("shared"):
                    needs_shared.append(path)

    shared_file = "scripts/setup/xray/shared.json"
    if needs_shared and (shared := read(shared_file, "shared")):
        faults += [f"{shared_file}: {text}"
                   for text in option_faults(shared["before"] + shared["after"], option_choices(options), "any script")]
        faults += [f"{shared_file}: {text}" for text in temporary_faults(shared["before"] + shared["after"])]
        faults += [f"{shared_file}: {text}" for text in shared_faults(shared, os.path.join(root, "scripts/setup/shared"))]
    left = set(glob.glob("scripts/**/xray/*", root_dir=root, recursive=True)) - files
    faults += [f"{path} belongs to no script in the options.json of its folder. Remove it" for path in sorted(left)]
    return faults, f"All {len(files)} X-ray files fit their scripts."
