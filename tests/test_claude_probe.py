"""Offline tests for roundtable/claude_probe.py. A fake executable stands in for the Claude CLI; no real CLI, no network."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]
PROBE=ROOT/'roundtable/claude_probe.py'
SIGNED_IN=dict(loggedIn=True,authMethod='claude.ai',apiProvider='firstParty',subscriptionType='max',email='secret@example.com')


class ClaudeProbeTests(unittest.TestCase):
    def fake(self, body):
        folder=tempfile.TemporaryDirectory();self.addCleanup(folder.cleanup)
        path=Path(folder.name)/'claude'
        path.write_text('#!/bin/sh\n'+body+'\n');path.chmod(0o755)
        return str(path)

    def run_probe(self, binary):
        done=subprocess.run([sys.executable,'-I','-B',str(PROBE),'--binary',binary],capture_output=True,text=True,timeout=60)
        self.assertEqual(done.returncode,0,done.stderr)
        self.assertEqual(len(done.stdout.strip().splitlines()),1)
        return done.stdout,json.loads(done.stdout)

    def test_signed_in_reports_plan_only(self):
        out,value=self.run_probe(self.fake("echo '%s'"%json.dumps(SIGNED_IN)))
        self.assertEqual(value,dict(ok=True,plan='max',version=None))
        self.assertNotIn('secret@example.com',out)

    def test_signed_in_reports_only_the_version_number(self):
        script=('if [ "$1" = "--version" ]; then echo "2.1.331 (Claude Code) build secret@example.com"; '
                "else echo '%s'; fi")%json.dumps(SIGNED_IN)
        out,value=self.run_probe(self.fake(script))
        self.assertEqual(value,dict(ok=True,plan='max',version='2.1.331'))
        self.assertNotIn('secret@example.com',out)

    def test_signed_out_gives_short_reason(self):
        out,value=self.run_probe(self.fake("echo 'Not logged in as secret@example.com' >&2; exit 1"))
        self.assertEqual(value,dict(ok=False,reason='not signed in'))
        self.assertNotIn('secret',out)

    def test_wrong_kind_of_login(self):
        bad=dict(SIGNED_IN,authMethod='api_key')
        out,value=self.run_probe(self.fake("echo '%s'"%json.dumps(bad)))
        self.assertFalse(value['ok']);self.assertNotIn('secret',out)

    def test_unparsable_output_is_never_echoed(self):
        out,value=self.run_probe(self.fake("echo 'TOKEN-abc123 hello'"))
        self.assertEqual(value,dict(ok=False,reason='status was unreadable'))
        self.assertNotIn('TOKEN',out)

    def test_missing_binary(self):
        _,value=self.run_probe('/nonexistent/claude')
        self.assertFalse(value['ok']);self.assertEqual(set(value),{'ok','reason'})


if __name__=='__main__':unittest.main()
