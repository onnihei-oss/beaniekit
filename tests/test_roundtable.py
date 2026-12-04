"""Tests use stubbed agent responses; they do not call Claude, Codex or Ollama."""
import importlib.util
import contextlib
import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("roundtable", ROOT / "roundtable" / "team_runner.py")
assert SPEC and SPEC.loader
roundtable = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = roundtable
SPEC.loader.exec_module(roundtable)


class RoundtableTests(unittest.TestCase):
    def test_team_load_and_mode_counts(self):
        config = roundtable.load_team(ROOT / "configs" / "team.json")
        self.assertEqual(len(roundtable.get_agents(config, "quick")), 3)
        self.assertEqual(len(roundtable.get_agents(config, "deep")), 5)

    def test_blank_brief_rejected(self):
        with self.assertRaises(roundtable.RoundtableError):
            roundtable.brief_text("   ", None)

    def test_plan_only_does_not_call_any_providers(self):
        cmd = [sys.executable, str(ROOT / "roundtable" / "team_runner.py"),
               "--topic", "Build a Godot testing tool"]
        result = subprocess.run(cmd, capture_output=True, text=True, check=True)
        data = json.loads(result.stdout)
        self.assertTrue(data["dry_run"])
        self.assertEqual(data["calls"], 5)

    def test_critic_receives_outputs_after_independence(self):
        team = roundtable.load_team(ROOT / "configs" / "team.json")
        prompts = []

        def fake_agent(agent, prompt, timeout, budget):
            prompts.append((agent.id, prompt))
            return {"id": agent.id, "title": agent.title,
                    "provider": agent.provider, "ok": True,
                    "response": f"Proposal from {agent.id}"}

        with patch.object(roundtable, "run_agent", side_effect=fake_agent):
            result = roundtable.orchestrate("Audio plugin breath cleanup", "Plan", "quick",
                                            "plan", team, 30, 1.0, 1)
        self.assertEqual(result["status"]["state"], "complete")
        self.assertEqual([x["id"] for x in result["independent"]],
                         ["creative-director", "technical-architect", "producer"])
        for _, prompt in prompts[:3]:
            self.assertNotIn("Proposal from", prompt)
        self.assertIn("Proposal from creative-director", prompts[3][1])
        self.assertIn("Proposal from technical-architect", prompts[4][1])
        self.assertIn("## Strongest dissent", prompts[4][1])

    def test_less_than_two_agents_prevents_fake_consensus(self):
        team = roundtable.load_team(ROOT / "configs" / "team.json")
        def fail(agent, prompt, timeout, budget):
            ok = agent.id == "creative-director"
            return {"id": agent.id, "title": agent.title, "provider": agent.provider,
                    "ok": ok, "response": "Idea" if ok else "", "error": "unavailable"}
        with patch.object(roundtable, "run_agent", side_effect=fail):
            result = roundtable.orchestrate("New game mechanic", "Plan", "quick",
                                            "brainstorm", team, 30, 1.0, 1)
        self.assertEqual(result["status"]["state"], "incomplete")
        self.assertFalse(result["reviews"])

    def test_reports_are_created_privately(self):
        with tempfile.TemporaryDirectory() as folder:
            file = Path(folder) / "decision.md"
            roundtable.private_write(file, "test")
            self.assertEqual(file.read_text(), "test")
            self.assertEqual(file.stat().st_mode & 0o077, 0)
            with self.assertRaises(FileExistsError):
                roundtable.private_write(file, "overwrite")

    def test_preview_counts_actual_reviewers_and_exposes_all_provider_states(self):
        team = roundtable.load_team(ROOT / "configs/team.json")
        team["reviewers"] = team["reviewers"][:1]
        with patch.object(roundtable, "run_agent") as agent, patch.object(roundtable, "provider_ready", return_value=True):
            plan = roundtable.preview_plan(team, "deep", "plan")
        self.assertEqual(plan["calls"], 7)
        self.assertEqual(len(plan["roles"]), 7)
        self.assertIsNone(plan["estimated_cost_usd"])
        self.assertFalse(plan["live_execution_enabled"])
        for role in plan["roles"]:
            self.assertEqual(role["binary_state"], "found-on-PATH")
            self.assertEqual(role["authentication"], "not-checked")
        agent.assert_not_called()

    def test_failed_critical_review_blocks_synthesis(self):
        team = roundtable.load_team(ROOT / "configs/team.json")
        called = []
        def fake(agent, prompt, timeout, budget):
            called.append(agent.id)
            return {"id": agent.id, "title": agent.title, "provider": agent.provider,
                    "ok": not agent.id.startswith("review-"), "response": "fixture"}
        with patch.object(roundtable, "run_agent", side_effect=fake):
            outcome = roundtable.orchestrate("brief", "title", "quick", "plan", team, 30, 1, 1)
        self.assertEqual(outcome["status"]["state"], "incomplete")
        self.assertNotIn("synthesis", called)

    def test_single_failed_proposal_remains_visible_as_partial(self):
        team = roundtable.load_team(ROOT / "configs/team.json")
        def fake(agent, prompt, timeout, budget):
            return {"id": agent.id, "title": agent.title, "provider": agent.provider,
                    "ok": agent.id != "producer", "response": "fixture"}
        with patch.object(roundtable, "run_agent", side_effect=fake):
            outcome = roundtable.orchestrate("brief", "title", "quick", "plan", team, 30, 1, 1)
        self.assertEqual(outcome["status"]["state"], "partial")

    def test_live_run_is_blocked_before_any_provider_call(self):
        with patch.object(roundtable, "run_agent") as agent, contextlib.redirect_stderr(io.StringIO()):
            result = roundtable.main(["--topic", "fixture", "--run"])
        self.assertEqual(result, 1)
        agent.assert_not_called()

    def test_codex_global_approval_flag_and_literal_stdin(self):
        completed = subprocess.CompletedProcess([], 0, stdout="Fixture planning answer", stderr="")
        prompt = "Planning fixture with literal $(ignored) and --run text"
        with tempfile.TemporaryDirectory() as directory, patch.object(roundtable.subprocess, "run", return_value=completed) as run:
            answer = roundtable.invoke_codex(prompt, 30, "", Path(directory))
        command = run.call_args.args[0]
        self.assertEqual(command[:4], ["codex", "--ask-for-approval", "never", "exec"])
        self.assertEqual(command[-1], "-")
        self.assertEqual(run.call_args.kwargs["input"], prompt)
        self.assertEqual(answer, "Fixture planning answer")

    def test_claude_json_error_is_not_mistaken_for_successful_proposal(self):
        payload = {"is_error": True, "subtype": "error_during_execution", "result": "Subscription usage unavailable"}
        completed = subprocess.CompletedProcess([], 0, stdout=json.dumps(payload), stderr="")
        with tempfile.TemporaryDirectory() as directory, patch.object(roundtable.subprocess, "run", return_value=completed):
            with self.assertRaisesRegex(roundtable.RoundtableError, "failed result"):
                roundtable.invoke_claude("fixture", 30, "", 1.0, Path(directory))


if __name__ == "__main__":
    unittest.main()
