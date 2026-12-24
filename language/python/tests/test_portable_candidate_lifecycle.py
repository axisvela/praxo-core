from __future__ import annotations

import asyncio
import hashlib
import json
import unittest

from praxo._portable_candidate import CandidateBindings, CandidateError, MCPBindingAbsent, MCPPlan, load_candidate
from praxo.agent import Session
from praxo.portable_config import ExtensionPlan, MCPServerBinding, PortableConfigError
from tests.candidate_support import Installer, Policy, Tool, definition, make_bindings


class OwnedTransport:
    def __init__(self, log, name, close_delay=0.0, fail_close=False):
        self.log = log
        self.name = name
        self.close_delay = close_delay
        self.fail_close = fail_close
        self.closes = 0

    async def close(self):
        self.closes += 1
        if self.close_delay:
            await asyncio.sleep(self.close_delay)
        self.log.append("close:" + self.name)
        if self.fail_close:
            raise RuntimeError("SECRET transport close detail")


class RecordingInstaller(Installer):
    def __init__(self, log):
        super().__init__()
        self.log = log
        self.install_delay = 0.0
        self.fail_install = ""
        self.block_cleanup = False
        self.cleanup_calls = []

    def plan(self, identifier, config):
        self.log.append("plan:" + identifier)
        return super().plan(identifier, config)

    def install(self, plan):
        self.log.append("install:" + plan.id)
        if self.install_delay:
            import time
            time.sleep(self.install_delay)
        if plan.id == self.fail_install:
            return None
        return plan.id

    def activate(self, installed):
        self.log.append("activate:" + installed)
        if installed == self.fail_activate:
            raise ValueError("activation failed")

    async def cleanup(self, installed):
        self.log.append("cleanup:" + installed)
        self.cleanup_calls.append(installed)
        if self.block_cleanup:
            await asyncio.sleep(30)


class CandidateLifecycleTests(unittest.IsolatedAsyncioTestCase):
    def host(self, log=None, servers=2):
        log = log if log is not None else []
        base, source, instance, factories = make_bindings()
        planner_calls = []

        def planner(identifier, binding):
            log.append("mcp-plan:" + binding)
            planner_calls.append(binding)
            if binding == "mcp.missing.v1":
                raise MCPBindingAbsent()
            if binding == "mcp.error.v1":
                raise RuntimeError("planner internal failure")
            known = {
                "calendar.remote.v1": ("calendar.calendar-read.v1", {"tools.list", "tools.call"}),
                "calendar.other.v1": ("calendar.secondary.v1", {"tools.list", "tools.call"}),
            }
            if binding not in known:
                raise MCPBindingAbsent()
            server_id, capabilities = known[binding]

            async def open_transport():
                log.append("open:" + binding)
                transport = OwnedTransport(log, binding)
                if binding == getattr(planner, "fail_open", None):
                    from praxo._candidate_resources import PartialResourceError
                    raise PartialResourceError(transport)
                return transport

            return MCPPlan(MCPServerBinding(server_id, binding, frozenset(capabilities)), open_transport)

        return CandidateBindings(base, planner), planner, log

    async def test_all_required_bindings_and_plans_preflight_before_open_or_model(self):
        raw = definition(extensions=False, servers=2)
        for failure in ("absent-server", "wrong-id", "wrong-binding", "missing-capability", "planner-error", "unsupported-capability", "missing-tool"):
            with self.subTest(failure=failure):
                base, model, tool, _ = make_bindings(capabilities=[] if failure == "unsupported-capability" else None)
                document = json.loads(raw)
                if failure == "absent-server":
                    document["mcpServers"][1]["binding"] = "mcp.missing.v1"
                elif failure == "planner-error":
                    document["mcpServers"][1]["binding"] = "mcp.error.v1"
                elif failure == "missing-tool":
                    document["agent"]["tools"].append({"name": "missing.tool", "binding": "tool.missing.v1"})
                opens = []

                async def open_transport():
                    opens.append(True)
                    raise AssertionError("transport opened before preflight")

                planner_log = []

                def planner(identifier, binding):
                    planner_log.append(binding)
                    if binding == "mcp.missing.v1":
                        raise MCPBindingAbsent()
                    if binding == "mcp.error.v1":
                        raise RuntimeError("boom")
                    instance = MCPServerBinding("calendar.calendar-read.v1" if identifier == "calendar.calendar-read.v1" else "calendar.secondary.v1", binding, frozenset({"tools.list", "tools.call"}))
                    if failure == "wrong-id":
                        instance = MCPServerBinding("wrong.v1", binding, instance.capabilities)
                    elif failure == "wrong-binding":
                        instance = MCPServerBinding(instance.id, "other.v1", instance.capabilities)
                    elif failure == "missing-capability":
                        instance = MCPServerBinding(instance.id, binding, frozenset({"tools.list"}))
                    return MCPPlan(instance, open_transport)

                if failure == "missing-tool":
                    document["agent"]["governance"]["toolScope"] = {"mode": "named", "names": ["catalog.lookup"]}
                with self.assertRaises(PortableConfigError) as raised:
                    await load_candidate(json.dumps(document).encode(), bindings=CandidateBindings(base, planner))
                self.assertEqual(raised.exception.diagnostics[0].code, "CONFIG_BINDING_UNRESOLVED" if failure != "unsupported-capability" else "CONFIG_CAPABILITY_UNSUPPORTED")
                self.assertEqual(opens, [])
                self.assertEqual(model.calls, 0)
                self.assertEqual(tool.calls, [])

    async def test_extension_plans_must_all_verify_before_any_transport_opens(self):
        log = []
        installer = RecordingInstaller(log)
        base, _, _, _ = make_bindings(installer=installer)
        opened = []

        async def open_transport():
            opened.append(True)
            return OwnedTransport(log, "server")

        planner = lambda identifier, binding: MCPPlan(
            MCPServerBinding(identifier, binding, frozenset({"tools.list", "tools.call"})), open_transport
        )
        for mode in ("verify", "mismatch", "required-plan"):
            with self.subTest(mode=mode):
                log.clear()
                opened.clear()
                installer.fail_verify = "memory.vector.v1" if mode == "verify" else ""
                installer.fail_plan = "memory.vector.v1" if mode == "required-plan" else ""
                original_plan = installer.plan

                def plan(identifier, config):
                    result = original_plan(identifier, config)
                    if identifier == "memory.vector.v1" and mode == "mismatch":
                        return ExtensionPlan("wrong.id.v1")
                    return result

                installer.plan = plan
                with self.assertRaises(CandidateError) as raised:
                    await load_candidate(definition(extensions=True, servers=2), bindings=CandidateBindings(base, planner))
                self.assertEqual(opened, [])
                self.assertEqual([e for e in log if e.startswith("open:")], [])
                self.assertFalse(any(e.startswith("install:") or e.startswith("activate:") for e in log))
                self.assertFalse(any(e.startswith("close:") or e.startswith("cleanup:") for e in log))
                self.assertIn(raised.exception.diagnostics[0].code, {"CONFIG_EXTENSION_UNRESOLVED", "CONFIG_EXTENSION_UNSUPPORTED"})

    async def test_extensions_require_full_lifecycle_before_install(self):
        base, _, _, _ = make_bindings()

        class PartialInstaller:
            def plan(self, identifier, config):
                return ExtensionPlan(identifier)

            def install(self, plan):
                raise AssertionError("must not install without cleanup")

        base.extension_installer = PartialInstaller()
        document = json.loads(definition(extensions=True, servers=1))
        document["mcpServers"] = []
        with self.assertRaises(PortableConfigError) as raised:
            await load_candidate(json.dumps(document).encode(), bindings=CandidateBindings(base))
        self.assertEqual(raised.exception.diagnostics[0].code, "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED")

    async def test_release_is_idempotent_reverse_order_and_closes_only_owned(self):
        log = []
        binding, planner, _ = self.host(log)
        installer = RecordingInstaller(log)
        binding.base.extension_installer = installer
        borrowed = OwnedTransport(log, "borrowed")
        original_planner = binding.mcp_planner

        def with_borrowed(identifier, name):
            if name == "borrowed.v1":
                return MCPPlan(MCPServerBinding("borrowed.server.v1", name, frozenset({"tools.list"})), None)
            return original_planner(identifier, name)

        document = json.loads(definition(extensions=True, servers=2))
        document["mcpServers"].append({"id": "borrowed.server.v1", "transport": "host-bound", "binding": "borrowed.v1", "capabilities": ["tools.list"]})
        original_bytes = json.dumps(document).encode()
        binding = CandidateBindings(binding.base, with_borrowed)

        created, report = await load_candidate(original_bytes, bindings=binding)
        self.assertIsNotNone(created)
        self.assertEqual(report.revision, hashlib.sha256(original_bytes).hexdigest())
        results = await asyncio.gather(*(report.release() for _ in range(16)))
        self.assertTrue(all(result == [] for result in results))
        self.assertEqual(await report.release(), [])
        events = log
        self.assertLess(events.index("cleanup:memory.vector.v1"), events.index("cleanup:middleware.pii-redaction.v1"))
        self.assertLess(events.index("cleanup:middleware.pii-redaction.v1"), events.index("close:calendar.other.v1"))
        self.assertLess(events.index("close:calendar.other.v1"), events.index("close:calendar.remote.v1"))
        self.assertEqual(sum(e.startswith("close:") for e in events), 2)
        self.assertNotIn("close:borrowed", events)
        self.assertEqual(borrowed.closes, 0)

    async def test_late_open_is_not_published_and_still_closed_once(self):
        log = []
        binding, planner, _ = self.host(log)
        release_open = asyncio.Event()
        late_closed = asyncio.Event()
        transport = OwnedTransport(log, "late")

        original_close = transport.close

        async def close_late():
            await original_close()
            late_closed.set()

        transport.close = close_late

        async def slow_open():
            await release_open.wait()
            return transport

        real_planner = planner

        def custom_planner(identifier, name):
            plan = real_planner(identifier, name)
            return MCPPlan(plan.binding, slow_open if name == "calendar.remote.v1" else None)

        binding = CandidateBindings(binding.base, custom_planner)
        with self.assertRaises(CandidateError) as raised:
            await load_candidate(definition(extensions=False, servers=1), bindings=binding, open_timeout=0.03, cleanup_timeout=0.03)
        self.assertEqual(raised.exception.diagnostics[0].code, "CONFIG_BINDING_UNRESOLVED")
        self.assertEqual(raised.exception.diagnostics[1].code, "CONFIG_CLEANUP_INCOMPLETE")
        self.assertEqual(raised.exception.report.revision, hashlib.sha256(definition(extensions=False, servers=1)).hexdigest())
        release_open.set()
        await asyncio.wait_for(late_closed.wait(), timeout=2)
        await asyncio.sleep(0.05)
        self.assertEqual(transport.closes, 1)
        still_incomplete = await raised.exception.report.release()
        self.assertIn("CONFIG_CLEANUP_INCOMPLETE", {item.code for item in still_incomplete})
        self.assertEqual(transport.closes, 1)

    async def test_partial_open_failure_closes_partial_resource_and_preserves_primary(self):
        from praxo._candidate_resources import PartialResourceError
        log = []
        binding, planner, _ = self.host(log)
        created_transport = OwnedTransport(log, "partial-open")

        async def failing_open():
            raise PartialResourceError(created_transport)

        original = planner
        def wrapped(identifier, name):
            plan = original(identifier, name)
            return MCPPlan(plan.binding, failing_open if name == "calendar.other.v1" else plan.open)
        binding = CandidateBindings(binding.base, wrapped)

        with self.assertRaises(CandidateError) as raised:
            await load_candidate(definition(extensions=False, servers=2), bindings=binding)
        self.assertEqual(raised.exception.diagnostics[0].code, "CONFIG_BINDING_UNRESOLVED")
        self.assertEqual(created_transport.closes, 1)
        self.assertIn("close:calendar.remote.v1", log)
        self.assertNotIn("open:calendar.other.v1", log)
        self.assertEqual(await raised.exception.report.release(), [])

    @staticmethod
    def events_append(installer, identifier):
        installer.log.append("install:" + identifier)

    async def test_partial_install_and_activation_failure_clean_partial_and_prior_resources(self):
        for mode in ("partial-install", "activate", "unowned"):
            with self.subTest(mode=mode):
                log = []
                binding, planner, _ = self.host(log)
                installer = RecordingInstaller(log)
                if mode == "unowned":
                    async def cleanup(value):
                        installer.log.append("cleanup:" + value)

                    class UnownedInstaller:
                        plan = installer.plan
                        verify = installer.verify
                        install = installer.install
                        activate = installer.activate
                        cleanup = None

                    binding.base.extension_installer = UnownedInstaller()
                else:
                    if mode == "partial-install":
                        original_install = installer.install

                        def partial(plan):
                            self.events_append(installer, plan.id)
                            if plan.id == "memory.vector.v1":
                                from praxo._candidate_resources import PartialResourceError
                                raise PartialResourceError(plan.id)
                            return original_install(plan)

                        installer.install = partial
                    else:
                        installer.fail_activate = "memory.vector.v1"
                    binding.base.extension_installer = installer
                with self.assertRaises(CandidateError) as raised:
                    await load_candidate(definition(extensions=True, servers=2), bindings=binding)
                self.assertEqual(raised.exception.diagnostics[0].code, (
                    "CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED" if mode == "unowned" else "CONFIG_EXTENSION_UNRESOLVED"
                ))
                self.assertEqual(log.count("close:calendar.other.v1") + log.count("close:calendar.remote.v1"), 2 if mode != "unowned" else 0)
                if mode != "unowned":
                    self.assertIn("cleanup:middleware.pii-redaction.v1", log)
                    if mode in ("partial-install", "activate"):
                        self.assertIn("cleanup:memory.vector.v1", log)

    async def test_uncooperative_extension_does_not_block_other_closes_or_claim_success(self):
        log = []
        binding, planner, _ = self.host(log)
        installer = RecordingInstaller(log)
        installer.fail_activate = "memory.vector.v1"
        installer.block_cleanup = True
        binding.base.extension_installer = installer

        with self.assertRaises(CandidateError) as raised:
            await load_candidate(definition(extensions=True, servers=2), bindings=binding, cleanup_timeout=0.03)
        diagnostics = raised.exception.diagnostics
        self.assertEqual(diagnostics[0].code, "CONFIG_EXTENSION_UNRESOLVED")
        self.assertIn("CONFIG_CLEANUP_INCOMPLETE", {item.code for item in diagnostics})
        self.assertIn("close:calendar.other.v1", log)
        self.assertIn("close:calendar.remote.v1", log)
        serialized = json.dumps([{"message": d.message} for d in diagnostics])
        self.assertNotIn("SECRET", serialized)

    async def test_cancellation_cleans_owned_resources_and_keeps_report(self):
        log = []
        binding, planner, _ = self.host(log)

        loop = asyncio.get_running_loop()
        entered = asyncio.Event()

        def blocked_install(plan):
            loop.call_soon_threadsafe(entered.set)
            import time
            time.sleep(0.3)
            return plan.id

        installer = RecordingInstaller(log)
        installer.install = blocked_install
        binding.base.extension_installer = installer

        task = asyncio.create_task(load_candidate(definition(extensions=True, servers=2), bindings=binding, cleanup_timeout=0.05))
        await asyncio.wait_for(entered.wait(), timeout=2)
        task.cancel()
        with self.assertRaises(asyncio.CancelledError) as caught:
            await task
        report = getattr(caught.exception, "candidate_report", None)
        self.assertIsNotNone(report)
        self.assertTrue(caught.exception.cleanup_diagnostics)
        await asyncio.sleep(0.4)
        self.assertIn("cleanup:middleware.pii-redaction.v1", log)
        self.assertIn("close:calendar.other.v1", log)
        self.assertIn("close:calendar.remote.v1", log)

    async def test_input_mutation_after_start_does_not_change_effective_revision(self):
        binding, planner, _ = self.host()
        raw = bytearray(definition(extensions=False, servers=1))
        expected_digest = hashlib.sha256(bytes(raw)).hexdigest()
        started = asyncio.Event()
        release = asyncio.Event()

        async def slow_open():
            started.set()
            await release.wait()
            return OwnedTransport([], "late-controlled")

        def planner_func(identifier, name):
            return MCPPlan(MCPServerBinding(identifier, name, frozenset({"tools.list", "tools.call"})), slow_open)

        binding = CandidateBindings(binding.base, planner_func)
        pending = asyncio.create_task(load_candidate(raw, bindings=binding))
        await asyncio.wait_for(started.wait(), timeout=2)
        raw[:] = b" " * len(raw)
        release.set()
        created, report = await pending
        self.assertEqual(report.revision, expected_digest)
        self.assertEqual((await created.run(Session("snapshot"), "run")).output, "done")
        await report.release()


if __name__ == "__main__":
    unittest.main()
