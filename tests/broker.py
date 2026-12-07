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
            with self.assertRaises(BROKER.BrokerError):
                BROKER.authorize_peer(right, os.getuid() + 1)
        finally:
            left.close()
            right.close()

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


if __name__ == "__main__":
    unittest.main()
