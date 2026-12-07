#!/usr/bin/env python3
import importlib.util
import os
import pathlib
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("docker_watchdog_broker", ROOT / "src/integrations/docker/broker.py")
BROKER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BROKER)


class BrokerProtocolTests(unittest.TestCase):
    def setUp(self):
        self.broker = BROKER.ActionBroker("/unused", os.getuid())

    def test_only_three_actions_are_exposed(self):
        class FakeDocker:
            def list_monitored(self): return ["a" * 64]
            def inspect(self, container_id): return {"id": container_id, "restart_allowed": False}
            def restart(self, container_id): return {"restarted": True}
        self.broker.docker = FakeDocker()
        self.assertEqual(self.broker.dispatch({"action": "list_monitored"}), {"containers": ["a" * 64]})
        self.assertEqual(self.broker.dispatch({"action": "inspect", "id": "a" * 64})["id"], "a" * 64)
        with self.assertRaises(BROKER.BrokerError):
            self.broker.dispatch({"action": "exec", "command": "id"})
        with self.assertRaises(BROKER.BrokerError):
            self.broker.dispatch({"action": "inspect", "id": "a" * 64, "extra": True})

    def test_invalid_container_ids_are_rejected(self):
        with self.assertRaises(BROKER.BrokerError):
            self.broker.dispatch({"action": "restart", "id": "../../etc/passwd"})

    def test_restart_rechecks_live_label(self):
        class FakeDocker:
            def inspect(self, _container_id): return {"restart_allowed": False}
            def restart(self, _container_id): raise AssertionError("must not restart")
        self.broker.docker = FakeDocker()
        with self.assertRaises(BROKER.BrokerError):
            self.broker.dispatch({"action": "restart", "id": "b" * 64})


if __name__ == "__main__":
    unittest.main()
