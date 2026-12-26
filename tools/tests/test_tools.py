"""Run with: python3 -m unittest discover -s tools/tests"""
import copy
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import build_index
import check_profiles as checker
import release
import submission

ROOT = checker.ROOT
VALIDATOR = checker.load_validator()
AJ179 = checker.read_json((ROOT / "profiles/ajazz/ajazz-aj179-v2-max.json").read_bytes())
USER = {"login": "some-user", "id": 12345}


def new_mouse(**changes):
    """A profile for a device that does not exist."""
    profile = copy.deepcopy(AJ179)
    profile.update({"id": "example-mouse", "name": "Example Mouse", "brand": "Example", "status": "unverified", **changes})
    connections = profile["connections"]
    connections["receiver"]["match"].update(vid="0xFFF0", pid="0x0001", product="Example Receiver")
    connections["usb"]["match"].update(vid="0xFFF0", pid="0x0002", product="Example Mouse")
    connections["bluetooth"]["match"]["nameContains"] = "Example Mouse"
    return profile


def form(profile, name="Example Mouse", notes="_No response_"):
    """The text GitHub makes from the form."""
    text = profile if isinstance(profile, str) else json.dumps(profile, indent=2)
    return (f"### Device name\n\n{name}\n\n### Type\n\nMouse\n\n### Modes\n\n2.4GHz\n\n### Profile\n\n```json\n{text}\n```\n\n"
            f"### Periphy and macOS version\n\nPeriphy 0.1.0, macOS 26.1\n\n### Notes\n\n{notes}\n\n### Test\n\n- [x] I tested this")


def review(profile, published=(AJ179,)):
    data = profile if isinstance(profile, bytes) else json.dumps(profile).encode()
    return checker.check_submission(data, list(published), VALIDATOR)


def statuses(result):
    return {check["key"]: check["status"] for check in result["checks"]}


class Checks(unittest.TestCase):
    def test_a_good_profile_passes(self):
        result = review(new_mouse())
        self.assertTrue(result["ok"], result["markdown"])
        self.assertEqual(result["path"], "example/example-mouse.json")
        self.assertEqual(result["markdown"].count("✅"), 4)
        json.dumps(result)

    def test_format_and_unknown_keys(self):
        broken = new_mouse()
        del broken["brand"]
        self.assertEqual(statuses(review(broken)), {"format": "fail", "safe": "skipped", "new": "skipped", "samples": "skipped"})
        self.assertEqual(statuses(review(new_mouse(script="run me")))["safe"], "fail")
        for data in [b"", b"[]", b"null", b"{", b"\xff\xfe", b'{"id": "a", "id": "b"}', b'{"a": NaN}', b"[" * 9000, b'{"a": "\\ud800"}', b"9" * 5000]:
            self.assertFalse(review(data)["ok"], data[:20])

    def test_size(self):
        profile = new_mouse()
        text = json.dumps(profile).encode()
        self.assertTrue(review(text + b" " * (checker.MAX_BYTES - len(text)))["ok"])
        self.assertEqual(statuses(review(text + b" " * (checker.MAX_BYTES - len(text) + 1)))["safe"], "fail")

    def test_requests_need_a_person(self):
        result = review(new_mouse(access="sends-requests"))
        self.assertEqual(statuses(result)["safe"], "review")
        self.assertFalse(result["ok"])
        self.assertIn("careful review", result["markdown"])

    def test_duplicates(self):
        same = {**copy.deepcopy(AJ179), "status": "unverified"}
        for profile in [same, {**same, "id": "other-id", "name": "ajazz aj179 v2 max "}, new_mouse(id=AJ179["id"])]:
            result = review(profile)
            self.assertEqual(result["duplicate"], AJ179["id"])
            self.assertEqual(statuses(result)["new"], "fail")
            self.assertIn("Confirm a device", result["markdown"])
        shared = review({**same, "id": "other-id", "name": "Other Mouse"})
        self.assertEqual((statuses(shared)["new"], shared["duplicate"]), ("review", None))
        # The same name with other IDs is another product.
        self.assertTrue(review(new_mouse(name=AJ179["name"]))["ok"])

    def test_samples(self):
        profile = new_mouse()
        profile["samples"][0]["expect"]["battery"] = 12
        result = review(profile)
        self.assertEqual(statuses(result), {"format": "pass", "safe": "pass", "new": "pass", "samples": "fail"})
        self.assertIn("gives battery 61, expected 12", result["markdown"])

    def test_things_a_submission_may_not_claim(self):
        self.assertEqual(statuses(review(new_mouse(status="maintainer-tested")))["format"], "fail")
        self.assertEqual(statuses(review(new_mouse(id="index")))["format"], "fail")
        self.assertEqual(statuses(review(new_mouse(name="Two\nlines")))["format"], "fail")

    def test_ids_never_leave_the_folder(self):
        for bad in ["../x", "a/b", "/x", ".", "a.json", "A", "a b", "a\n", "a--b", "-a", "$(id)", "", "ａ"]:
            result = review(new_mouse(id=bad))
            self.assertFalse(result["ok"], repr(bad))
            self.assertIsNone(result["path"], repr(bad))
        for brand, folder in [("../../etc", "etc"), ("$(id)", "id"), ("Größe", "groe"), ("鼠标", "other"), ("Sam's", "sams")]:
            self.assertEqual(review(new_mouse(brand=brand))["path"], f"{folder}/example-mouse.json")

    def test_untrusted_text_in_the_checklist_is_only_text(self):
        evil = "`</details>`\n\n# Hello @someone [x](https://example.com) <img src=x> #1"
        for profile in [new_mouse(type=evil), new_mouse(**{evil: 1})]:
            lines = review(profile)["markdown"].split("\n")
            for line in lines:
                self.assertRegex(line, r"^(- \S+ [^`@<]*|  - `[^`]*`)$")

    def test_published_profiles_are_compared(self):
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            def write(path, profile):
                (folder / path).parent.mkdir(exist_ok=True)
                (folder / path).write_text(json.dumps(profile))
            def problems():
                return {name: found for name, found, _ in checker.check_published(folder, VALIDATOR) if found}
            write("example/example-mouse.json", new_mouse())
            (folder / "index.json").write_text("{}")
            self.assertEqual(problems(), {})
            write("example/second.json", new_mouse(id="second"))
            self.assertIn("same receiver", problems()["example/second.json"][0])
            (folder / "example/second.json").unlink()
            write("wrong/example-mouse.json", new_mouse())
            self.assertIn("belongs in example/example-mouse.json", problems()["wrong/example-mouse.json"])
            shutil.rmtree(folder / "wrong")
            (folder / "example/link.json").symlink_to(folder / "example/example-mouse.json")
            self.assertEqual(problems(), {"example/link.json": ["is not a plain file"]})


class Index(unittest.TestCase):
    def test_index(self):
        import hashlib
        index = json.loads(build_index.build(ROOT / "profiles", VALIDATOR)[0])
        self.assertEqual(index["schema"], 1)
        entry = next(entry for entry in index["profiles"] if entry["id"] == AJ179["id"])
        data = (ROOT / "profiles/ajazz/ajazz-aj179-v2-max.json").read_bytes()
        self.assertEqual(entry, {"file": "ajazz/ajazz-aj179-v2-max.json", "id": "ajazz-aj179-v2-max", "schema": 1,
                                 "sha256": hashlib.sha256(data).hexdigest()})

    def test_a_bad_profile_stops_it(self):
        with tempfile.TemporaryDirectory() as folder:
            folder = Path(folder)
            self.assertRaises(ValueError, build_index.build, folder, VALIDATOR)
            (folder / "x").mkdir()
            (folder / "x/a.json").write_text("{}")
            self.assertRaises(ValueError, build_index.build, folder, VALIDATOR)


class DeviceTable(unittest.TestCase):
    README = f"before\n{build_index.START}\nold\n{build_index.END}\nafter\n"

    def test_the_readme_is_up_to_date(self):
        _, profiles = build_index.build(ROOT / "profiles", VALIDATOR)
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        # GitHub adds rows for new profiles later, so only the markers and columns must be right.
        self.assertIn(build_index.table([]), build_index.with_table(readme, profiles))

    def test_only_the_table_changes(self):
        text = build_index.with_table(self.README, [new_mouse()])
        self.assertTrue(text.startswith("before\n") and text.endswith("\nafter\n"))
        self.assertNotIn("old", text)
        self.assertIn("| Example Mouse | Mouse | Battery | Battery | Charging | Made with the tutorial, not checked yet |", text)
        self.assertEqual(build_index.with_table(text, [new_mouse()]), text)

    def test_names_are_only_text(self):
        name = "A | B <img src=x>\n[c](http://d) `e` @someone " + build_index.END
        text = build_index.with_table(self.README, [new_mouse(name=name)])
        row = text.split(build_index.START)[1].split(build_index.END)[0].strip().splitlines()[-1]
        self.assertEqual(row.count("|"), 7)
        for part in ("<", "[", "`", "@", "http:"):
            self.assertNotIn(part, row)
        self.assertEqual(build_index.with_table(text, [new_mouse(name=name)]), text)

    def test_missing_markers(self):
        for readme in ("nothing", self.README + build_index.END, build_index.END + build_index.START):
            with self.assertRaises(ValueError):
                build_index.with_table(readme, [])


class Release(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        (self.root / "App").mkdir()
        self.write()

    def write(self, version="0.2.0", build="2", heading="## 0.2.0 (2027-01-31)", body="- Something new"):
        (self.root / "App/project.yml").write_text(f"    # MARKETING_VERSION is here\n    MARKETING_VERSION: {version}\n"
                                                   f"    CURRENT_PROJECT_VERSION: {build}\n")
        (self.root / "CHANGELOG.md").write_text(f"# Changelog\n\n{heading}\n\n{body}\n\n## 0.1.0 (2027-01-01)\n\n- First\n")

    def appcast(self, *updates, signature='sparkle:edSignature="abc"', end="<!-- sparkle-signatures:\nedSignature: x\n-->"):
        items = "".join(f"<item><sparkle:version>{build}</sparkle:version>"
                        f"<sparkle:shortVersionString>{version}</sparkle:shortVersionString>"
                        f'<enclosure url="https://example.com/v{version}/Periphy-{version}.dmg" {signature}/></item>'
                        for build, version in updates)
        path = self.root / "appcast.xml"
        path.write_text('<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>'
                        f"{items}</channel></rss>{end}")
        return path

    def fails(self, text, *arguments):
        with self.assertRaisesRegex(ValueError, text):
            release.check(*arguments, root=self.root)

    def test_a_good_release(self):
        self.assertEqual(release.check("v0.2.0", root=self.root), "Periphy 0.2.0, build 2")
        self.assertEqual(release.notes("0.2.0", self.root), "- Something new\n")
        self.assertEqual(release.notes("0.1.0", self.root), "- First\n")
        self.appcast((1, "0.1.0"))
        release.check("v0.2.0", root=self.root)
        # Running a stopped release again is fine.
        self.appcast((1, "0.1.0"), (2, "0.2.0"))
        release.check("v0.2.0", root=self.root)

    def test_tag_and_numbers(self):
        self.fails("tag", "v0.2.1")
        self.fails("tag", "0.2.0")
        for version in ("0.2", "v0.2.0", "0.2.0-beta", "0.02.0"):
            self.write(version=version)
            self.fails("must look like")
        for build in ("0", "2.1", "two"):
            self.write(build=build)
            self.fails("build number")

    def test_the_build_number_must_rise(self):
        self.appcast((2, "0.1.0"))
        self.fails("higher than 2")
        self.appcast((1, "0.2.0"))
        self.fails("released already")

    def test_notes(self):
        self.write(heading="## 0.2.0 (unreleased)")
        self.fails("unreleased")
        self.write(body="")
        self.fails("empty")
        self.write(heading="## 0.2.01")
        self.fails("no section")

    def test_the_finished_list(self):
        self.assertIn("signed", release.check_appcast(self.appcast((2, "0.2.0")), self.root))
        for path, text in ((lambda: self.appcast((1, "0.1.0")), "does not offer"),
                           (lambda: self.appcast((2, "0.2.0"), signature=""), "download is not signed"),
                           (lambda: self.appcast((2, "0.2.0"), end=""), "list itself")):
            with self.assertRaisesRegex(ValueError, text):
                release.check_appcast(path(), self.root)


class Texts(unittest.TestCase):
    def test_extract(self):
        self.assertEqual(json.loads(submission.extract(form(AJ179))), AJ179)
        self.assertEqual(json.loads(submission.extract(form(AJ179).replace("\n", "\r\n"))), AJ179)
        self.assertEqual(submission.extract("### Profile\n\n{}\n\n### Notes\n\nx"), "{}")
        # Someone pasted a whole code block into the field.
        self.assertEqual(submission.extract("### Profile\n\n````json\n```json\n{\n}\n```\n````\n\n### Notes"), "{\n}")
        for empty in [None, "", "hello", "### Profile\n\n_No response_\n\n### Notes", "### Profile\n\n```json\n\n```\n\n### Notes"]:
            self.assertIsNone(submission.extract(empty))

    def test_a_later_profile_heading_is_ignored(self):
        body = form(new_mouse(), notes="### Profile\n\n```json\n{}\n```")
        self.assertEqual(json.loads(submission.extract(body))["id"], "example-mouse")

    def test_plain(self):
        self.assertEqual(submission.plain("AJAZZ AJ179 V2 MAX"), "AJAZZ AJ179 V2 MAX")
        self.assertEqual(submission.plain("Sam's mouse (2.4GHz) 鼠标"), "Sam's mouse (2.4GHz) 鼠标")
        for text in ["@someone", "#1", "[a](b)", "`id`", "<b>", "a\nCo-Authored-By: x <y@z>", "$(id)", "*a*", "https://x.y"]:
            self.assertNotRegex(submission.plain(text), r"[@#\[\]`<>\n$*:_]", text)
        self.assertEqual(submission.plain("@#"), "a device")
        self.assertLessEqual(len(submission.plain("x" * 999)), 80)


class FakeGitHub(submission.GitHub):
    """Keeps one issue, its comments and the pull requests in memory."""

    def __init__(self, origin, body, labels=("new-device",), user=USER, state="open"):
        super().__init__("owner/name")
        self.origin = origin
        self.issue = {"number": 7, "state": state, "body": body, "user": user, "labels": [{"name": name} for name in labels]}
        self.notes, self.pulls, self.log = [], [], []

    @property
    def labels(self):
        return {label["name"] for label in self.issue["labels"]}

    def branches(self):
        return subprocess.run(["git", "-C", self.origin, "branch", "--format=%(refname:short)"],
                              capture_output=True, text=True, check=True).stdout.split()

    def call(self, method, path, data=None):
        self.log.append((method, path))
        if (method, path) == ("GET", "issues/7"):
            return copy.deepcopy(self.issue)
        if path.startswith("issues/7/comments"):
            if method == "GET":
                return self.notes
            self.notes.append({"id": len(self.notes) + 1, "user": {"login": submission.BOT}, **data})
        elif path.startswith("issues/comments/"):
            self.notes[int(path.split("/")[-1]) - 1].update(data)
        elif path == "issues/7/labels":
            self.issue["labels"] += [{"name": name} for name in data["labels"]]
        elif path.startswith("issues/7/labels/"):
            self.issue["labels"] = [label for label in self.issue["labels"] if label["name"] != path.split("/")[-1]]
        elif path.startswith("pulls?"):
            return [pull for pull in self.pulls if not pull.get("closed")]
        elif path == "pulls":
            self.pulls.append({"number": 20 + len(self.pulls), **data})
            return self.pulls[-1]
        elif path.startswith("pulls/"):
            next(pull for pull in self.pulls if pull["number"] == int(path.split("/")[-1])).update(data)
        else:
            raise AssertionError((method, path))


class WholeRun(unittest.TestCase):
    """Runs against a real git repository in a temporary folder."""

    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.folder)
        self.origin, self.work = self.folder / "origin.git", self.folder / "work"
        self.git(self.folder, "init", "--quiet", "--bare", "-b", "main", str(self.origin))
        self.git(self.folder, "clone", "--quiet", str(self.origin), str(self.work))
        # Not the whole folder: it grows, and may one day hold a device like the ones made up here.
        shutil.copytree(ROOT / "profiles/ajazz", self.work / "profiles/ajazz")
        self.git(self.work, "add", ".")
        self.git(self.work, "-c", "user.name=m", "-c", "user.email=m@example.com", "commit", "--quiet", "-m", "start")
        self.git(self.work, "push", "--quiet", "origin", "HEAD:main")

    def git(self, folder, *arguments):
        return subprocess.run(["git", "-C", str(folder), *arguments], capture_output=True, text=True, check=True).stdout.strip()

    def handle(self, github):
        """Like GitHub, which starts every run with a fresh copy of main."""
        work = Path(tempfile.mkdtemp(dir=self.folder)) / "work"
        self.git(self.folder, "clone", "--quiet", str(self.origin), str(work))
        return submission.handle(github, 7, work)

    def run_on(self, body, **options):
        github = FakeGitHub(self.origin, body, **options)
        return github, self.handle(github)

    def test_a_good_submission_becomes_a_pull_request(self):
        github, answer = self.run_on(form(new_mouse()))
        self.assertEqual(answer, "pull request #20")
        self.assertEqual(github.labels, {"new-device", "ready-for-review"})
        self.assertIn("#20", github.notes[0]["body"])
        self.assertTrue(github.pulls[0]["body"].startswith("Closes #7\n"))
        self.assertEqual(github.pulls[0]["title"], "Add Example Mouse")
        branch = "submission/issue-7"
        self.assertEqual(self.git(self.origin, "log", "-1", "--format=%an|%ae|%cn|%ce", branch),
                         "some-user|12345+some-user@users.noreply.github.com|github-actions[bot]|"
                         "41898282+github-actions[bot]@users.noreply.github.com")
        self.assertEqual(self.git(self.origin, "diff", "--name-only", f"main...{branch}"), "profiles/example/example-mouse.json")
        saved = self.git(self.origin, "show", f"{branch}:profiles/example/example-mouse.json")
        self.assertEqual(json.loads(saved), new_mouse())

    def test_editing_updates_the_same_comment_and_pull_request(self):
        github, _ = self.run_on(form(new_mouse()))
        first = self.git(self.origin, "rev-parse", "submission/issue-7")
        self.handle(github)
        self.assertEqual(self.git(self.origin, "rev-parse", "submission/issue-7"), first, "nothing changed")

        github.issue["body"] = form(new_mouse(name="Example Mouse 2", id="example-mouse-2"))
        self.handle(github)
        self.assertEqual((len(github.notes), len(github.pulls)), (1, 1))
        self.assertEqual(github.pulls[0]["title"], "Add Example Mouse 2")
        self.assertEqual(self.git(self.origin, "diff", "--name-only", "main...submission/issue-7"),
                         "profiles/example/example-mouse-2.json")

        # Broken now: the branch goes, so the old version cannot be merged.
        github.issue["body"] = form("{")
        self.assertEqual(self.handle(github), "needs fixes")
        self.assertEqual(github.labels, {"new-device", "needs-fixes"})
        self.assertEqual(github.branches(), ["main"])
        github.pulls[0]["closed"] = True  # what GitHub does when the branch is gone
        github.issue["body"] = form(new_mouse())
        self.assertEqual(self.handle(github), "pull request #21")
        self.assertEqual(github.labels, {"new-device", "ready-for-review"})

    def test_failing_submissions_get_no_pull_request(self):
        for body in ["", "text", form("{}"), form({**AJ179, "status": "unverified"}), form(new_mouse(access="sends-requests"))]:
            github, answer = self.run_on(body)
            self.assertEqual((answer, github.pulls, github.branches()), ("needs fixes", [], ["main"]))
            self.assertEqual(github.labels, {"new-device", "needs-fixes"})
            self.assertEqual(len(github.notes), 1)

    def test_hostile_names_change_nothing_else(self):
        name = "`id` $(touch pwned) @someone #1 \"; touch pwned; <!-- "
        github, _ = self.run_on(form(new_mouse(name=name, brand="$(touch pwned)")))
        self.assertEqual(github.branches(), ["main", "submission/issue-7"])
        self.assertEqual(list(self.folder.rglob("pwned")), [])
        message = self.git(self.origin, "log", "-1", "--format=%B", "submission/issue-7")
        self.assertNotRegex(github.pulls[0]["title"] + message.split("\n")[0], r"[@#`$<]")
        self.assertNotIn("@someone", github.notes[0]["body"])

    def test_other_issues_are_left_alone(self):
        for options in [{"labels": ()}, {"labels": ("confirmation",)}, {"state": "closed"}]:
            github, answer = self.run_on(form(new_mouse()), **options)
            self.assertEqual((answer, github.log), ("nothing to do", [("GET", "issues/7")]))

    def test_someone_else_cannot_pose_as_the_bot(self):
        github = FakeGitHub(self.origin, form(new_mouse()))
        github.notes.append({"id": 1, "user": {"login": "some-user"}, "body": submission.MARKER + " all good"})
        self.handle(github)
        self.assertEqual(github.notes[0]["body"], submission.MARKER + " all good")
        self.assertEqual(len(github.notes), 2)


if __name__ == "__main__":
    unittest.main()
