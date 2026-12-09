#!/usr/bin/env python3
import importlib.util
import os
import pathlib
import socket
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("docker_watchdog_broker", ROOT / "src/integrations/docker/broker.py")
BROKER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BROKER)


class BrokerProtocolTests(unittest.TestCase):
    def setUp(self):
        self.broker = BROKER.ActionBroker("/unused", os.getuid(), "watchdog.enable", "watchdog.restart")

    def test_only_three_actions_are_exposed(self):
        class FakeDocker:
            def list_monitored(self): return [{"id": "a" * 64, "name": "example"}]
            def inspect(self, container_id): return {"id": container_id, "restart_allowed": False}
            def restart(self, container_id): return {"restarted": True}
        self.broker.docker = FakeDocker()
        self.assertEqual(
            self.broker.dispatch({"action": "list_monitored"}),
            {"containers": [{"id": "a" * 64, "name": "example"}]},
        )
        self.assertEqual(self.broker.dispatch({"action": "inspect", "id": "a" * 64})["id"], "a" * 64)
        with self.assertRaises(BROKER.BrokerError):
            self.broker.dispatch({"action": "exec", "command": "id"})
        with self.assertRaises(BROKER.BrokerError):
            self.broker.dispatch({"action": "inspect", "id": "a" * 64, "extra": True})

    def test_list_monitored_returns_container_ids_and_names(self):
        docker = BROKER.DockerAPI("/unused", "watchdog.enable", "watchdog.restart")
        docker.versioned = lambda _method, _path: __import__("json").dumps([
            {"Id": "a" * 64, "Names": ["/watchtower"]},
            {"Id": "b" * 64, "Names": ["/docker-mailserver"]},
        ]).encode()
        self.assertEqual(
            docker.list_monitored(),
            [
                {"id": "a" * 64, "name": "watchtower"},
                {"id": "b" * 64, "name": "docker-mailserver"},
            ],
        )

    def test_list_monitored_rejects_missing_container_name(self):
        docker = BROKER.DockerAPI("/unused", "watchdog.enable", "watchdog.restart")
        docker.versioned = lambda _method, _path: __import__("json").dumps([
            {"Id": "a" * 64, "Names": []},
        ]).encode()
        with self.assertRaises(BROKER.BrokerError):
            docker.list_monitored()

    def test_peer_credentials_are_kernel_reported(self):
        left, right = socket.socketpair()
        try:
            _pid, uid, _gid = BROKER.authorize_peer(right, os.getuid())
            self.assertEqual(uid, os.getuid())
            # A socketpair always reports the calling process's own UID,
            # so a rejection through authorize_peer is only observable
            # when the caller is not root: root is authorized for
            # administrative CLI use (see test_authorize_uid_allows_root).
            if os.getuid() != 0:
                with self.assertRaises(BROKER.BrokerError):
                    BROKER.authorize_peer(right, os.getuid() + 1)
            else:
                # Root is authorized even for an unrelated client UID.
                BROKER.authorize_peer(right, os.getuid() + 1)
        finally:
            left.close()
            right.close()

    def test_authorize_uid_allows_client_and_root(self):
        self.assertTrue(BROKER.authorize_uid(995, 995))
        self.assertTrue(BROKER.authorize_uid(10001, 10001))
        self.assertTrue(BROKER.authorize_uid(0, 995))
        self.assertTrue(BROKER.authorize_uid(0, 10001))

    def test_authorize_uid_rejects_other_uids(self):
        self.assertFalse(BROKER.authorize_uid(1000, 995))
        self.assertFalse(BROKER.authorize_uid(1001, 1000))
        self.assertFalse(BROKER.authorize_uid(500, 995))
        self.assertFalse(BROKER.authorize_uid(1000, 0))

    def test_duplicate_json_keys_are_rejected(self):
        with self.assertRaises(BROKER.BrokerError):
            BROKER.reject_duplicate_json_keys([("action", "list_monitored"), ("action", "restart")])

    def test_docker_endpoint_rejects_regular_files(self):
        with tempfile.NamedTemporaryFile() as endpoint:
            connection = BROKER.UnixHTTPConnection(endpoint.name)
            with self.assertRaises(BROKER.BrokerError):
                connection.connect()

    def test_custom_label_policy_is_validated(self):
        self.assertEqual(BROKER.LABEL_PATTERN.fullmatch("custom.monitor").group(0), "custom.monitor")
        self.assertIsNone(BROKER.LABEL_PATTERN.fullmatch("bad label"))

    def test_invalid_container_ids_are_rejected(self):
        with self.assertRaises(BROKER.BrokerError):
            self.broker.dispatch({"action": "restart", "id": "../../etc/passwd"})

    def test_restart_rechecks_live_label(self):
        class FakeDocker(BROKER.DockerAPI):
            def __init__(self):
                self.restarted = False
            def inspect(self, _container_id):
                return {"restart_allowed": False}
            def versioned(self, _method, _path):
                self.restarted = True
                return b""
        fake = FakeDocker()
        self.broker.docker = fake
        with self.assertRaises(BROKER.BrokerError):
            self.broker.dispatch({"action": "restart", "id": "b" * 64})
        self.assertFalse(fake.restarted, "Docker restart endpoint must not be called")


    def test_forbidden_actions_never_reach_docker_api(self):
        class RecordingDocker:
            def __init__(self):
                self.calls = []
            def list_monitored(self):
                self.calls.append(("GET", "containers"))
                return []
            def inspect(self, container_id):
                self.calls.append(("GET", "inspect", container_id))
                return {"id": container_id, "restart_allowed": False}
            def restart(self, container_id):
                self.calls.append(("POST", "restart", container_id))
                raise AssertionError("restart must not be called for a forbidden request")

        docker = RecordingDocker()
        self.broker.docker = docker
        forbidden = [
            {"action": "exec", "id": "a" * 64, "command": "id"},
            {"action": "create", "image": "alpine"},
            {"action": "delete", "id": "a" * 64},
            {"action": "logs", "id": "a" * 64},
            {"action": "prune"},
            {"action": "list_monitored", "filters": {"all": True}},
            {"action": "inspect", "id": "a" * 64, "path": "/"},
            {"action": "restart", "id": "../../etc/passwd"},
            {"action": "restart", "id": "a" * 64, "force": True},
        ]
        for request in forbidden:
            with self.subTest(request=request):
                with self.assertRaises(BROKER.BrokerError):
                    self.broker.dispatch(request)
        self.assertEqual(docker.calls, [], "forbidden requests must not invoke any Docker API operation")

    def test_allowed_actions_use_only_expected_docker_operations(self):
        class RecordingDocker:
            def __init__(self):
                self.calls = []
            def list_monitored(self):
                self.calls.append(("GET", "containers"))
                return []
            def inspect(self, container_id):
                self.calls.append(("GET", "inspect", container_id))
                return {"id": container_id, "restart_allowed": False}

        docker = RecordingDocker()
        self.broker.docker = docker
        self.assertEqual(self.broker.dispatch({"action": "list_monitored"}), {"containers": []})
        self.assertEqual(self.broker.dispatch({"action": "inspect", "id": "c" * 64})["id"], "c" * 64)
        self.assertEqual(docker.calls, [
            ("GET", "containers"),
            ("GET", "inspect", "c" * 64),
        ], "read-only actions must never issue a mutating Docker API request")

    def test_restart_requires_live_restart_label_before_api_mutation(self):
        class RecordingDocker(BROKER.DockerAPI):
            def __init__(self, socket_path, enable_label, restart_label):
                super().__init__(socket_path, enable_label, restart_label)
                self.calls = []
            def inspect(self, container_id):
                self.calls.append(("GET", "inspect", container_id))
                return {"id": container_id, "restart_allowed": False}
            def versioned(self, method, path):
                self.calls.append((method, path))
                return b""

        docker = RecordingDocker("/unused", "watchdog.enable", "watchdog.restart")
        self.broker.docker = docker
        with self.assertRaises(BROKER.BrokerError):
            self.broker.dispatch({"action": "restart", "id": "d" * 64})
        self.assertEqual(
            docker.calls,
            [("GET", "inspect", "d" * 64)],
            "restart must re-read live labels and deny the mutating endpoint",
        )


if __name__ == "__main__":
    unittest.main()
