#!/usr/bin/env python3
"""
Handles an issue made with the "New device" form: checks the profile in it,
comments, sets a label, and opens a pull request if every check passes.

Run by .github/workflows/check-submission.yml:
    GH_TOKEN=... GITHUB_REPOSITORY=owner/name python3 tools/submission.py ISSUE_NUMBER

Everything in the issue is untrusted. It is only ever parsed or written to a
file, never run, and never used in a command, a path or a branch name. Those use
the issue number and the profile's ID after it was checked.
"""
import json
import os
import re
import subprocess
import sys

from check_profiles import ROOT, check_published, check_submission, code, load_validator, read_json

FORM_LABEL = "new-device"
READY, FIXES = "ready-for-review", "needs-fixes"
MARKER = "<!-- periphy-submission-check -->"
BOT = "github-actions[bot]"
BOT_EMAIL = "41898282+github-actions[bot]@users.noreply.github.com"
KEY_ORDER = ["schema", "id", "name", "brand", "type", "status", "access", "connections", "chargeReminderHours", "samples"]


# ---------------------------------------------------------------- issue text

def extract(body):
    """The text in the form's "Profile" field, or None. Accepts it with or without a code block."""
    lines = (body or "").replace("\r\n", "\n").split("\n")
    try:
        start = lines.index("### Profile") + 1
    except ValueError:
        return None
    text = []
    for line in lines[start:]:
        if line.startswith("### "):
            break
        # JSON has no lines like this. A pasted code block adds more of them.
        if re.fullmatch(r"\s*(`{3,}|~{3,})\s*\w*\s*", line):
            if any(part.strip() for part in text):
                break
            continue
        text.append(line)
    found = "\n".join(text).strip()
    return found if found and found != "_No response_" else None


def plain(text, limit=80):
    """Untrusted text for a title or commit message: no line breaks, mentions, links or formatting."""
    text = re.sub(r"[^\w .,+&()'/-]", " ", str(text).replace("_", " "))
    return re.sub(r"\s+", " ", text).strip(" -")[:limit].strip() or "a device"


def comment_text(result, pull=None):
    lines = [MARKER]
    if result is None:
        lines += ["I could not find a profile in this issue.", "",
                  "Please edit the issue and paste the profile below the heading \"Profile\"."]
    else:
        lines += ["Thank you for sharing. These checks ran on the profile:", "", result["markdown"], ""]
        needs_person = any(check["status"] == "review" for check in result["checks"])
        failed = any(check["status"] in ("fail", "skipped") for check in result["checks"])
        if result["ok"]:
            lines.append(f"Everything passed. Pull request #{pull} adds the profile once a maintainer has looked at it.")
        elif failed:
            lines.append("Please edit the issue to fix what is marked. The checks run again by themselves."
                         if not result["duplicate"] else "A confirmation helps more than a second profile here.")
        elif needs_person:
            lines.append("A maintainer has to look at this one, so there is no pull request yet.")
    lines += ["", "What the checks mean is in docs/CONTRIBUTING.md."]
    return "\n".join(lines)


# ---------------------------------------------------------------- GitHub

class GitHub:
    """The few calls needed, through the gh command."""

    def __init__(self, repository):
        if not re.fullmatch(r"[\w.-]+/[\w.-]+", repository):
            raise ValueError("GITHUB_REPOSITORY must look like owner/name")
        self.repository = repository

    def call(self, method, path, data=None):
        command = ["gh", "api", "--method", method, f"repos/{self.repository}/{path}"]
        if data is not None:
            command += ["--input", "-"]
        done = subprocess.run(command, input=None if data is None else json.dumps(data), text=True,
                              capture_output=True, check=False)
        if done.returncode:
            raise RuntimeError(f"{method} {path}: {done.stderr.strip()[:300]}")
        return json.loads(done.stdout) if done.stdout.strip() else None

    def comments(self, number):
        found, page = [], 1
        while True:
            some = self.call("GET", f"issues/{number}/comments?per_page=100&page={page}")
            found += some
            if len(some) < 100:
                return found
            page += 1

    def say(self, number, text):
        """One comment per issue. Only the bot's own one is ever changed."""
        for comment in self.comments(number):
            if comment["user"]["login"] == BOT and comment["body"].startswith(MARKER):
                if comment["body"] != text:
                    self.call("PATCH", f"issues/comments/{comment['id']}", {"body": text})
                return
        self.call("POST", f"issues/{number}/comments", {"body": text})

    def set_label(self, issue, wanted, other):
        have = {label["name"] for label in issue["labels"]}
        if other in have:
            self.call("DELETE", f"issues/{issue['number']}/labels/{other}")
        if wanted not in have:
            self.call("POST", f"issues/{issue['number']}/labels", {"labels": [wanted]})

    def open_pull(self, branch):
        owner = self.repository.split("/")[0]
        pulls = self.call("GET", f"pulls?state=open&head={owner}:{branch}")
        return pulls[0]["number"] if pulls else None


# ---------------------------------------------------------------- branch

def git(root, *arguments, env=None, check=True):
    done = subprocess.run(["git", "-C", str(root), *arguments], text=True, capture_output=True, check=False,
                          env={**os.environ, **(env or {})})
    if check and done.returncode:
        raise RuntimeError(f"git {arguments[0]}: {done.stderr.strip()[:300]}")
    return done


def branch_name(number):
    return f"submission/issue-{int(number)}"


def file_text(profile):
    ordered = {key: profile[key] for key in KEY_ORDER if key in profile}
    return json.dumps({**ordered, **profile}, ensure_ascii=False, indent=2) + "\n"


def push_branch(root, number, path, text, name, user):
    """Commits the profile on top of main. The submitter is the author, so they get the credit."""
    login, user_id = str(user["login"]), int(user["id"])
    if not re.fullmatch(r"[A-Za-z0-9_-]+(\[bot\])?", login):
        raise ValueError("unexpected login")
    branch = branch_name(number)
    git(root, "fetch", "--quiet", "origin", "main")
    has_branch = git(root, "fetch", "--quiet", "origin", f"+{branch}:refs/remotes/origin/{branch}", check=False).returncode == 0
    if has_branch:
        changed = git(root, "diff", "--name-only", f"origin/main...origin/{branch}").stdout.split()
        if changed == [path] and git(root, "show", f"origin/{branch}:{path}").stdout == text:
            return False
    git(root, "checkout", "--quiet", "--force", "-B", branch, "origin/main")
    file = root / path
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(text, encoding="utf-8")
    git(root, "add", "--", path)
    git(root, "commit", "--quiet", "-m", f"Add {name}", "-m", f"Profile from issue #{number}.", env={
        "GIT_AUTHOR_NAME": login, "GIT_AUTHOR_EMAIL": f"{user_id}+{login}@users.noreply.github.com",
        "GIT_COMMITTER_NAME": BOT, "GIT_COMMITTER_EMAIL": BOT_EMAIL})
    git(root, "push", "--quiet", "--force", "origin", f"HEAD:refs/heads/{branch}")
    return True


def delete_branch(root, number):
    """GitHub then closes the pull request, so an old version cannot be merged by mistake."""
    if git(root, "ls-remote", "--heads", "origin", branch_name(number)).stdout.strip():
        git(root, "push", "--quiet", "origin", "--delete", branch_name(number))


def pull_text(result, number, user, checklist):
    return "\n".join([
        f"Closes #{int(number)}", "",
        f"Adds {code(result['name'])} from a submission by {code(user['login'])}.", "",
        checklist, "",
        "Before merging, please look at the profile itself, and use \"Create a merge commit\" so the submitter "
        "stays the author. Editing the issue updates this pull request."])


# ---------------------------------------------------------------- all together

def handle(github, number, root=ROOT):
    issue = github.call("GET", f"issues/{int(number)}")
    labels = {label["name"] for label in issue["labels"]}
    if "pull_request" in issue or issue["state"] != "open" or FORM_LABEL not in labels:
        return "nothing to do"

    validator = load_validator()
    text = extract(issue["body"])
    result = None
    if text is not None:
        published = [profile for _, _, profile in check_published(root / "profiles", validator) if profile]
        result = check_submission(text.encode("utf-8", "replace"), published, validator)

    pull = None
    if result and result["ok"]:
        path = f"profiles/{result['path']}"
        name = plain(result["name"])
        push_branch(root, number, path, file_text(read_json(text)), name, issue["user"])
        branch = branch_name(number)
        pull = github.open_pull(branch)
        fields = {"title": f"Add {name}", "body": pull_text(result, number, issue["user"], result["markdown"])}
        if pull:
            github.call("PATCH", f"pulls/{pull}", fields)
        else:
            pull = github.call("POST", "pulls", {**fields, "head": branch, "base": "main"})["number"]
    else:
        delete_branch(root, number)

    github.say(number, comment_text(result, pull))
    github.set_label(issue, *((READY, FIXES) if pull else (FIXES, READY)))
    return f"pull request #{pull}" if pull else "needs fixes"


def main():
    if len(sys.argv) != 2 or not sys.argv[1].isdigit():
        sys.exit("Give the number of an issue.")
    print(handle(GitHub(os.environ["GITHUB_REPOSITORY"]), int(sys.argv[1])))


if __name__ == "__main__":
    main()
