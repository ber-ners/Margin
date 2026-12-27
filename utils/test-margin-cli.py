#!/usr/bin/env python3
"""Exercise a real marginctl and installer with a stub API and temporary homes.

Build marginctl (or use the bundled binary), then run:
  python3 utils/test-margin-cli.py /path/to/marginctl
No Margin process, live credentials, installed skill, or real database is used.
"""

import json
import os
from pathlib import Path
import socket
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread
import unittest

ROOT = Path(__file__).resolve().parents[1]
SKILL = ROOT / "skills" / "margin"
if len(sys.argv) < 2:
    raise SystemExit("Usage: test-margin-cli.py /path/to/marginctl [unittest options]")
BINARY = Path(sys.argv.pop(1)).resolve()
REQUEST_ID = "196BDA31-5DF6-4EDD-8EFF-1EB0299F0090"


class FakeMargin(BaseHTTPRequestHandler):
    def send_json(self, result):
        body = json.dumps(result).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path != "/health" or self.headers.get("Authorization"):
            self.send_error(400)
            return
        self.send_json({
            "ok": True, "enabled": True, "port": self.server.server_port,
            "accessMode": "readOnly", "allowDelete": False, "buildVariant": "debug",
        })

    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.rpc_requests.append(request)
        method = request["method"]
        params = request["params"]
        if params.get("title") == "Drop synthetic receipt":
            self.connection.shutdown(socket.SHUT_RDWR)
            self.close_connection = True
            return
        envelope = {"jsonrpc": "2.0", "id": request["id"]}
        if params.get("title") == "Synthetic redirect" and self.path == "/rpc":
            self.send_response(307)
            self.send_header("Location", "/different-instance")
            self.end_headers()
            return
        if params.get("title") == "Wrong response id":
            envelope["id"] += 1
        if params.get("summary") == "Show synthetic conflict":
            envelope["error"] = {
                "code": -32009,
                "message": "Schedule overlaps 1 item",
                "data": {"errorCode": "CONFLICT_SCHEDULE", "details": [{"itemId": REQUEST_ID}]},
            }
        elif method == "events.get":
            synthetic = self.headers.get("Authorization")
            if synthetic == "Bearer synthetic-missing":
                envelope["error"] = {"code": -32005, "message": "Synthetic missing",
                                     "data": {"errorCode": "NOT_FOUND", "retryable": False}}
            else:
                data = {"errorCode": "INTERNAL_ERROR"}
                if synthetic != "Bearer synthetic-legacy-error":
                    data["retryable"] = synthetic == "Bearer synthetic-retryable"
                envelope["error"] = {"code": -32603, "message": "Synthetic internal failure", "data": data}
        elif method == "system.status":
            envelope["result"] = {"data": {"timeZone": "Asia/Shanghai"}}
        elif method == "schema.get":
            supports_request_id = self.headers.get("Authorization") != "Bearer synthetic-legacy"
            schema_params = [{"name": "requestId"}] if supports_request_id else []
            envelope["result"] = {"data": {"methods": [{"name": "plan.apply", "params": schema_params}]}}
        else:
            envelope["result"] = {"data": {"method": method, "params": params}}
            if method == "undo.apply":
                envelope["result"]["data"]["operationId"] = params["operationId"]
            elif params.get("title") != "Missing operation id":
                envelope["result"]["operationId"] = params.get("requestId", REQUEST_ID)
        self.send_json(envelope)

    def log_message(self, *_args):
        pass


class FakeMarginInstance(ThreadingHTTPServer):
    def __init__(self):
        super().__init__(("127.0.0.1", 0), FakeMargin)
        self.rpc_requests = []


def clean_env(home):
    return {"HOME": str(home), "PATH": os.defpath, "LC_ALL": "C"}


class MarginCLITest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = FakeMarginInstance()
        cls.selected_server = FakeMarginInstance()
        cls.thread = Thread(target=cls.server.serve_forever, daemon=True)
        cls.selected_thread = Thread(target=cls.selected_server.serve_forever, daemon=True)
        cls.thread.start()
        cls.selected_thread.start()
        cls.endpoint = f"http://127.0.0.1:{cls.server.server_port}"
        cls.selected_endpoint = f"http://127.0.0.1:{cls.selected_server.server_port}"

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join()
        cls.selected_server.shutdown()
        cls.selected_server.server_close()
        cls.selected_thread.join()

    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)

    def cli(self, *args, input=None, env=None):
        return subprocess.run(
            [str(BINARY), *args], input=input, text=True, capture_output=True,
            env=clean_env(self.home) | (env or {}), timeout=15, check=False,
        )

    def data(self, result):
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        return json.loads(result.stdout)["data"]

    def error(self, result, code, exit_status):
        self.assertEqual(result.returncode, exit_status, result)
        self.assertEqual(result.stdout, "")
        error = json.loads(result.stderr)["error"]
        self.assertEqual(error["code"], code)
        return error

    def test_auth_rotates_private_file_and_never_removes_a_directory(self):
        path = self.home / ".config/margin/agent.json"
        for token in ("temporary-first", "temporary-second"):
            self.data(self.cli("auth", "set", "--token-stdin", input=token))
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertEqual(json.loads(path.read_text())["token"], token)
        self.data(self.cli("auth", "clear"))
        path.mkdir()
        (path / "keep").touch()
        self.assertNotEqual(self.cli("auth", "clear").returncode, 0)
        self.assertTrue((path / "keep").is_file())

    def test_plan_reads_stdin_once_and_overrides_conflict_policy(self):
        payload = json.dumps({"conflictPolicy": "warn", "operations": [{"type": "createTask", "title": "Study"}]})
        result = self.cli("--endpoint", self.endpoint, "plan", "preview", "--input", "-", "--conflict", "fail", input=payload)
        data = self.data(result)
        self.assertEqual(data["method"], "plan.preview")
        self.assertEqual(data["params"]["conflictPolicy"], "fail")
        self.assertEqual(data["params"]["operations"], json.loads(payload)["operations"])

    def test_input_preserves_numeric_alerts_and_boolean_types(self):
        payload = '{"operations":[{"type":"createEvent","alertOffset":0,"isAllDay":false}]}'
        result = self.cli("--endpoint", self.endpoint, "plan", "preview", "--input", "-", input=payload)
        event = self.data(result)["params"]["operations"][0]
        self.assertIn(type(event["alertOffset"]), (int, float))
        self.assertEqual(event["alertOffset"], 0)
        self.assertIs(event["isAllDay"], False)

    def test_refuses_unsupported_dry_run_without_sending_a_write(self):
        before = len(self.server.rpc_requests)
        result = self.cli("--endpoint", self.endpoint, "tasks", "create", "--title", "Test",
                          "--input", "-", input='{"dryRun":true}')
        self.error(result, "INVALID_PARAMS", 2)
        self.assertEqual(len(self.server.rpc_requests), before)

    def test_bad_receipts_and_redirects_do_not_confirm_writes(self):
        for title in ("Wrong response id", "Missing operation id", "Synthetic redirect"):
            before = len(self.server.rpc_requests)
            result = self.cli("--endpoint", self.endpoint, "tasks", "create", "--title", title)
            self.error(result, "WRITE_OUTCOME_UNKNOWN", 1)
            self.assertEqual(len(self.server.rpc_requests), before + 1)

    def test_request_id_is_forwarded_only_on_apply(self):
        payload = '{"operations":[]}'
        common = ("--endpoint", self.endpoint, "--input", "-", "plan", "apply", "--request-id", REQUEST_ID)
        self.assertEqual(self.data(self.cli(*common, input=payload))["params"]["requestId"], REQUEST_ID)
        self.assertNotIn("requestId", self.data(self.cli(*common, "--dry-run", input=payload))["params"])
        self.error(self.cli(*common, "--input", "-"), "INVALID_PARAMS", 2)
        self.error(self.cli(*common, "--token", "synthetic-legacy", input=payload), "INVALID_STATE", 5)

    def test_event_link_is_not_used_as_the_agent_endpoint(self):
        link = "https://example.com/meeting"
        for endpoint_flag in ("--endpoint", "--url"):
            result = self.cli(endpoint_flag, self.endpoint, "events", "create", "--title", "Demo", "--url", link)
            self.assertEqual(self.data(result)["params"]["url"], link)
        update = self.cli("events", "update", REQUEST_ID, "--endpoint", self.endpoint, f"--url={link}")
        self.assertEqual(self.data(update)["params"]["url"], link)
        self.error(self.cli("--endpoint", link, "events", "create", "--title", "Demo"), "INVALID_PARAMS", 2)

    def test_ambiguous_legacy_event_endpoint_writes_to_neither_instance(self):
        port = self.selected_server.server_port
        update = ("events", "update", REQUEST_ID, "--title", "Synthetic edit")
        create = ("events", "create", "--title", "Synthetic event", "--start", "2026-06-16", "--end", "2026-06-17")
        env = {"MARGIN_AGENT_URL": self.endpoint}
        default_before = len(self.server.rpc_requests)
        selected_before = len(self.selected_server.rpc_requests)
        cases = (
            (*create, "--url", self.selected_endpoint),
            (*create, f"--url={self.selected_endpoint}/rpc"),
            (*update, "--url", f"http://localhost:{port}"),
            (*update, f"--url=http://[::1]:{port}"),
            (*update, "--url", "http://localhost"),
            (*create, "--port", str(port), "--url", self.selected_endpoint),
            (*create, "--endpoint=", "--url", self.selected_endpoint),
            ("--endpoint", self.selected_endpoint, "--endpoint=", *update, "--url", self.selected_endpoint),
        )
        for args in cases:
            with self.subTest(args=args):
                result = self.cli(*args, env=env)
                problem = self.error(result, "INVALID_PARAMS", 2)
                self.assertFalse(problem["retryable"])
                self.assertIn("--endpoint", problem["hint"])
                self.assertEqual(len(self.server.rpc_requests), default_before, "implicit instance received an RPC")
                self.assertEqual(len(self.selected_server.rpc_requests), selected_before, "other instance received an RPC")

    def test_unambiguous_event_endpoint_and_link_forms_use_the_intended_instance(self):
        env = {"MARGIN_AGENT_URL": self.endpoint}
        update = ("events", "update", REQUEST_ID)
        create = ("events", "create", "--title", "Synthetic event", "--start", "2026-06-16", "--end", "2026-06-17")
        public = "https://example.com/meeting"
        local = "http://localhost:8080/private-calendar"
        default_before = len(self.server.rpc_requests)
        selected_before = len(self.selected_server.rpc_requests)
        cases = (
            (("--url", self.selected_endpoint, *create, "--url", public), "events.create", public),
            ((f"--url={self.selected_endpoint}", *update), "events.update", None),
            (("--endpoint", self.selected_endpoint, *create, "--url", local), "events.create", local),
            ((*update, f"--url={local}", f"--endpoint={self.selected_endpoint}"), "events.update", local),
            ((*update, "--url=http://[::1]:8080/local", "--endpoint", self.selected_endpoint),
             "events.update", "http://[::1]:8080/local"),
        )
        for offset, (args, method, link) in enumerate(cases, 1):
            with self.subTest(args=args):
                returned = self.data(self.cli(*args, env=env))
                self.assertEqual(returned["params"].get("url"), link)
                self.assertEqual(len(self.server.rpc_requests), default_before)
                self.assertEqual(len(self.selected_server.rpc_requests), selected_before + offset)
                self.assertEqual(self.selected_server.rpc_requests[-1]["method"], method)
        secure_local_link = "https://localhost:8443/local"
        default = (
            ((*create, "--url", public), "events.create", public),
            ((*update, f"--url={secure_local_link}"), "events.update", secure_local_link),
            (create, "events.create", None),
        )
        for offset, (args, method, link) in enumerate(default, 1):
            with self.subTest(args=args):
                returned = self.data(self.cli(*args, env=env))
                self.assertEqual(returned["params"].get("url"), link)
                self.assertEqual(len(self.server.rpc_requests), default_before + offset)
                self.assertEqual(self.server.rpc_requests[-1]["method"], method)
                self.assertEqual(len(self.selected_server.rpc_requests), selected_before + len(cases))

    def test_external_undo_requires_one_explicit_operation_id(self):
        opts = ("--endpoint", self.endpoint, "undo")
        self.error(self.cli(*opts), "INVALID_PARAMS", 2)
        self.error(self.cli(*opts, REQUEST_ID, REQUEST_ID), "INVALID_PARAMS", 2)
        self.assertEqual(self.data(self.cli(*opts, REQUEST_ID))["params"]["operationId"], REQUEST_ID)

    def test_status_distinguishes_online_from_authenticated_and_names_build(self):
        opts = ("--endpoint", self.endpoint, "status")
        online = self.data(self.cli(*opts))
        self.assertTrue(online["running"])
        self.assertEqual(online["buildVariant"], "debug")
        self.assertFalse(online["authenticated"])
        auth = self.data(self.cli("--endpoint", self.endpoint + "/rpc", "status", "--token", "synthetic"))
        self.assertTrue(auth["authenticated"])
        self.assertEqual(auth["timeZone"], "Asia/Shanghai")

    def test_lost_write_receipt_is_not_reported_as_safe_to_retry(self):
        result = self.cli("--endpoint", self.endpoint, "tasks", "create", "--title", "Drop synthetic receipt")
        self.assertFalse(self.error(result, "WRITE_OUTCOME_UNKNOWN", 1)["retryable"])

    def test_missing_and_internal_error_retry_flags_remain_distinct(self):
        args = ("--endpoint", self.endpoint, "events", "get", REQUEST_ID)
        for token, code, status, retryable in (
            ("synthetic-missing", "NOT_FOUND", 5, False),
            ("synthetic-internal", "INTERNAL_ERROR", 1, False),
            ("synthetic-legacy-error", "INTERNAL_ERROR", 1, False),
            ("synthetic-retryable", "INTERNAL_ERROR", 1, True),
        ):
            with self.subTest(token=token):
                result = self.cli(*args, "--token", token)
                self.assertEqual(self.error(result, code, status)["retryable"], retryable)

    def test_schedule_conflict_details_stay_machine_readable(self):
        result = self.cli("--endpoint", self.endpoint, "plan", "preview", "--input", "-",
                          input='{"summary":"Show synthetic conflict","operations":[]}')
        error = self.error(result, "CONFLICT_SCHEDULE", 4)
        self.assertEqual(error["details"]["conflicts"], [{"itemId": REQUEST_ID}])

    def test_alert_sign_normalization_and_negative_numeric_literals(self):
        for flag_val, expected in (("300", -300), ("-300", -300), ("0", 0)):
            with self.subTest(alert=flag_val):
                res = self.data(self.cli(
                    "--endpoint", self.endpoint,
                    "events", "create",
                    "--title", "Standup",
                    "--start", "2026-12-27T09:00:00Z",
                    "--end", "2026-12-27T09:30:00Z",
                    "--alert", flag_val,
                ))
                self.assertEqual(res["params"]["alertOffset"], expected)

        block_res = self.data(self.cli(
            "--endpoint", self.endpoint,
            "blocks", "create",
            "--task", REQUEST_ID,
            "--start", "2026-12-27T10:00:00Z",
            "--end", "2026-12-27T11:00:00Z",
            "--alert", "600",
        ))
        self.assertEqual(block_res["params"]["alertOffset"], -600)

    def test_input_merge_strict_booleans_and_leading_dry_run(self):
        created_task = self.data(self.cli(
            "--endpoint", self.endpoint, "tasks", "create", "--input", "-",
            input='{"title":"From JSON"}',
        ))
        self.assertEqual(created_task["params"]["title"], "From JSON")

        created_list = self.data(self.cli(
            "--endpoint", self.endpoint, "lists", "create", "--input", "-",
            input='{"title":"Work"}',
        ))
        self.assertEqual(created_list["params"]["title"], "Work")

        bad_bool = self.cli(
            "--endpoint", self.endpoint, "captures", "convert", REQUEST_ID,
            "--kind", "task", "--archive", "flase",
        )
        self.error(bad_bool, "INVALID_PARAMS", 2)

        preview = self.data(self.cli(
            "--endpoint", self.endpoint, "plan", "--dry-run", "apply", "--input", "-",
            input='{"summary":"Preview via leading dry-run","operations":[]}',
        ))
        self.assertEqual(preview["method"], "plan.preview")


class InstallerTest(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.destination = self.home / ".agents" / "skills" / "margin"

    def run_install(self, *args, source=SKILL, env=None):
        return subprocess.run(
            ["/bin/bash", str(source / "scripts" / "install-skill.sh"), "--target", "codex", *args],
            text=True, capture_output=True, env=env or clean_env(self.home), check=False,
        )

    def test_default_is_portable_and_reinstall_from_same_path_is_safe(self):
        self.assertEqual(self.run_install("--dry-run").returncode, 0)
        self.assertFalse(self.destination.parent.exists())
        install = self.run_install()
        self.assertEqual(install.returncode, 0, install.stderr)
        self.assertFalse(self.destination.is_symlink())
        self.assertTrue((self.destination / "SKILL.md").is_file())
        self.assertEqual(self.run_install("--replace", source=self.destination).returncode, 0)
        self.assertTrue((self.destination / "SKILL.md").is_file())

    def test_local_edits_survive_refusal_and_explicit_replacement(self):
        self.assertEqual(self.run_install().returncode, 0)
        custom = self.destination / "my-notes.txt"
        custom.write_text("personal addition", encoding="utf-8")
        result = self.run_install()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(custom.read_text(encoding="utf-8"), "personal addition")
        replaced = self.run_install("--replace")
        self.assertEqual(replaced.returncode, 0, replaced.stderr)
        backups = list(self.destination.parent.glob(".margin-backup.*/margin"))
        self.assertEqual(len(backups), 1)
        self.assertEqual((backups[0] / custom.name).read_text(encoding="utf-8"), "personal addition")
        self.assertTrue((self.destination / "SKILL.md").is_file())

    def test_explicit_symlink_and_conversion_to_portable_copy(self):
        self.assertEqual(self.run_install("--symlink").returncode, 0)
        self.assertTrue(self.destination.is_symlink())
        self.assertEqual(self.run_install("--replace", "--copy").returncode, 0)
        self.assertFalse(self.destination.is_symlink())
        self.assertTrue((self.destination / "SKILL.md").is_file())

    def test_failed_staging_keeps_previous_install(self):
        self.assertEqual(self.run_install().returncode, 0)
        custom = self.destination / "local.txt"
        custom.write_text("keep", encoding="utf-8")
        tools = self.home / "test-bin"
        tools.mkdir()
        fail_copy = tools / "cp"
        fail_copy.write_text("#!/bin/sh\nexit 77\n", encoding="utf-8")
        fail_copy.chmod(0o700)
        env = clean_env(self.home)
        env["PATH"] = str(tools) + os.pathsep + env["PATH"]
        self.assertEqual(self.run_install("--replace", env=env).returncode, 77)
        self.assertEqual(custom.read_text(encoding="utf-8"), "keep")
        self.assertFalse(list(self.destination.parent.glob(".margin-*")))


if __name__ == "__main__":
    unittest.main()
