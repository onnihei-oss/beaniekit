"""Offline live-service tests. No provider binaries, credentials or network calls."""
import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import pwd
import unittest
from unittest.mock import patch

ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('live_service', ROOT/'roundtable/live_service.py')
live=importlib.util.module_from_spec(spec);spec.loader.exec_module(live)


def request(**changes):
    value=dict(version=1,runID='00000000-0000-0000-0000-000000000001',sessionID='00000000-0000-0000-0000-000000000002',
               question='What should BeanieKit build next?',objective='plan',claude=sys.executable,codex=sys.executable,
               maxCalls=4,tokenStop=100000,perCallSeconds=45,totalSeconds=180)
    value.update(changes)
    value.update(deadlineNanoseconds=live.continuous_nanoseconds()+int(value['totalSeconds'])*1_000_000_000,bootSessionID=live.boot_session_id())
    return value


def raw(stdout='', stderr='', state='succeeded', exitCode=0):
    return dict(stdout=stdout,stderr=stderr,state=state,exitCode=exitCode)


def reply(provider, answer='A proposal', tokens=10):
    if provider=='claude':
        value=dict(subtype='success',is_error=False,num_turns=1,result=answer,
                   usage=dict(input_tokens=tokens,cache_creation_input_tokens=2,cache_read_input_tokens=3,output_tokens=4),
                   modelUsage={'example-model':{}})
        if tokens is None: value['usage']={}
        return raw(json.dumps(value))
    usage={'input_tokens':tokens,'output_tokens':4} if tokens is not None else {}
    return raw('\n'.join(json.dumps(x) for x in [dict(type='thread.started'),
        dict(type='item.completed',item=dict(type='agent_message',text=answer)),dict(type='turn.completed',usage=usage)]))


class FakeRunner:
    def __init__(self, fail=None, missing=None, tokens=10): self.prompts=[];self.fail=fail;self.missing=missing;self.tokens=tokens
    def __call__(self, command, prompt, directory, env, timeout):
        if 'auth' in command:return raw(json.dumps(dict(loggedIn=True,authMethod='claude.ai',apiProvider='firstParty',subscriptionType='max')))
        if 'login' in command:return raw(stderr='Logged in using ChatGPT')
        index=len(self.prompts);self.prompts.append(prompt)
        if index==self.fail:return raw(state='timedOut',exitCode=-15)
        return reply(live.ROLES[index][0],f'Answer-{index}',None if index==self.missing else self.tokens)


class LiveRoundtableTests(unittest.TestCase):
    def execute(self, value=None, runner=None, clock=None):
        with tempfile.TemporaryDirectory() as temp:
            return live.execute(value or request(),Path(temp),runner or FakeRunner(),**({'clock':clock} if clock else {}))
    def test_independent_proposals_then_critic_then_synthesis(self):
        runner=FakeRunner(); result=self.execute(runner=runner)
        self.assertEqual(result['state'],'complete');self.assertEqual(result['callsStarted'],4)
        self.assertNotIn('Answer-',runner.prompts[0]);self.assertNotIn('Answer-',runner.prompts[1])
        self.assertIn('Answer-0',runner.prompts[2]);self.assertIn('Answer-1',runner.prompts[2])
        self.assertIn('Answer-2',runner.prompts[3]);self.assertIn('dissent',runner.prompts[3])
        self.assertEqual(result['reportedTokens'],66) # Claude cache creation/read included.
    def test_call_limit_stops_without_synthesis(self):
        runner=FakeRunner();result=self.execute(request(maxCalls=2),runner)
        self.assertEqual(result['state'],'usageLimit');self.assertEqual(len(runner.prompts),2)
    def test_token_threshold_stops_before_next_call_and_keeps_reply(self):
        runner=FakeRunner(tokens=2000);result=self.execute(request(tokenStop=1000),runner)
        self.assertEqual(result['state'],'usageLimit');self.assertEqual(len(runner.prompts),1)
        self.assertGreater(result['reportedTokens'],1000);self.assertTrue(result['turns'][0]['response'])
    def test_missing_usage_is_unknown_and_stops_further_calls(self):
        runner=FakeRunner(missing=0);result=self.execute(runner=runner)
        self.assertEqual(result['state'],'usageUnknown');self.assertTrue(result['usageUnknown'])
        self.assertEqual(len(runner.prompts),1);self.assertIsNone(result['turns'][0]['tokens'])
    def test_failed_independent_or_review_never_produces_fake_synthesis(self):
        for index in [0,1,2]:
            runner=FakeRunner(fail=index);result=self.execute(runner=runner)
            self.assertEqual(result['state'],'failed');self.assertEqual(len(runner.prompts),index+1)
            self.assertTrue(result['usageUnknown']);self.assertEqual(result['turns'][-1]['state'],'timedOut')
    def test_api_auth_is_rejected_before_inference(self):
        calls=[]
        def runner(cmd,prompt,*args):
            calls.append(prompt);return raw(json.dumps(dict(loggedIn=True,authMethod='api_key',apiProvider='firstParty',subscriptionType='max')))
        result=self.execute(runner=runner)
        self.assertEqual(result['callsStarted'],0);self.assertEqual(result['state'],'failed');self.assertEqual(calls,[''])
    def test_session_deadline_includes_authentication(self):
        times=iter([0,0,200,200,200])
        result=self.execute(clock=lambda:next(times))
        self.assertEqual(result['state'],'failed');self.assertEqual(result['callsStarted'],0)
    def test_environment_excludes_credentials_routes_helpers_and_plugins(self):
        source={k:'sensitive' for k in ['OPENAI_API_KEY','CODEX_API_KEY','ANTHROPIC_API_KEY','ANTHROPIC_AUTH_TOKEN',
            'CLAUDE_CODE_OAUTH_TOKEN','ANTHROPIC_BASE_URL','CODEX_ACCESS_TOKEN','CODEX_HOME','CLAUDE_CONFIG_DIR','PYTHONPATH','FORCE_AUTOUPDATE_PLUGINS']}
        source['HOME']='/home/example';env=live.clean_environment(source)
        self.assertEqual(env['HOME'],'/home/example')
        for key in source:
            if key!='HOME':self.assertNotIn(key,env)
    def test_environment_always_names_the_real_account(self):
        # Regression: a HOME-only parent (the app's worker env) left USER/LOGNAME unset and Claude reported signed out.
        account=pwd.getpwuid(os.getuid()).pw_name
        for source in ({'HOME':'/home/example'},{'HOME':'/home/example','USER':'someone-else','LOGNAME':'someone-else'}):
            env=live.clean_environment(source)
            self.assertEqual((env['USER'],env['LOGNAME']),(account,account))
    def test_command_boundaries_use_per_process_restrictions_not_global_config(self):
        profile=live.sandbox_profile(Path('/fixture/home with spaces'))
        for provider in ['claude','codex']:
            auth,cmd=live.commands(provider,'/fixture/'+provider,Path('/fixture/runtime'),profile)
            self.assertEqual(cmd[:3],['/usr/bin/sandbox-exec','-p',profile])
            self.assertNotIn('--dangerously-skip-permissions',cmd)
            if provider=='codex':
                self.assertIn('--ignore-user-config',cmd);self.assertIn('features.view_image=false',cmd)
                self.assertNotIn('tools.view_image=false',cmd);self.assertIn('forced_login_method="chatgpt"',cmd)
                self.assertFalse(any(x.startswith('model_providers.openai.') for x in cmd))
            else:self.assertIn('--restricted',cmd);self.assertEqual(cmd[cmd.index('--tools')+1],'')
    def test_invalid_limits_and_oversized_question_fail_before_runner(self):
        for changes in [dict(maxCalls=5),dict(tokenStop=0),dict(perCallSeconds=61),dict(totalSeconds=1000),dict(question='x'*8193)]:
            runner=FakeRunner()
            with self.assertRaises(live.LiveError):self.execute(request(**changes),runner)
            self.assertEqual(runner.prompts,[])
    def test_unexpected_tool_items_fail_closed(self):
        data='\n'.join([json.dumps(dict(type='item.started',item=dict(type='command_execution'))),reply('codex')['stdout']])
        with self.assertRaises(live.LiveError):live.parse_reply('codex',raw(data))
        with self.assertRaises((live.LiveError,ValueError)):live.parse_reply('codex',raw('not-json'))
        with self.assertRaises(live.LiveError):live.parse_reply('claude',raw(json.dumps(dict(is_error=True,subtype='error'))))
    def test_exact_codex_disabled_host_setup_notice_is_not_a_tool(self):
        notice=json.dumps(dict(type='item.completed',item=dict(type='error',message='Code Mode is unavailable because code-mode host is disabled. Code mode will fail closed; enable `features.code_mode_host` and install `codex-code-mode-host`.')))
        parsed=live.parse_reply('codex',raw(notice+'\n'+reply('codex')['stdout']))
        self.assertEqual(parsed['response'],'A proposal');self.assertTrue(parsed['warnings'])
        for data in [notice+'\n'+notice+'\n'+reply('codex')['stdout'], json.dumps(dict(type='turn.started'))+'\n'+notice+'\n'+reply('codex')['stdout'],
                     notice.replace('Code mode will fail closed','Unknown config ignored')+'\n'+reply('codex')['stdout']]:
            with self.assertRaises(live.LiveError):live.parse_reply('codex',raw(data))
    def test_stderr_separate_from_protocol_and_redacted_in_result(self):
        response=reply('codex');response['stderr']='Warning: account-private-info'
        parsed=live.parse_reply('codex',response)
        self.assertTrue(parsed['warnings']);self.assertNotIn('account-private-info',json.dumps(parsed))
    def test_bounded_transport_stdin_separate_output_and_timeout(self):
        with tempfile.TemporaryDirectory() as temp:
            cmd=[sys.executable,'-c','import sys; x=sys.stdin.read();sys.stderr.write("diagnostic");sys.stdout.write(x)']
            value=live.bounded_process(cmd,'a'*100_000,temp,dict(os.environ),2)
            self.assertEqual(value['stdout'],'a'*100_000);self.assertEqual(value['stderr'],'diagnostic')
            value=live.bounded_process([sys.executable,'-c','import time;time.sleep(10)'],'',temp,dict(os.environ),.1)
            self.assertEqual(value['state'],'timedOut')
    def test_oversized_output_is_bounded_and_process_stopped(self):
        with tempfile.TemporaryDirectory() as temp:
            value=live.bounded_process([sys.executable,'-c','print("x"*1000000)'],'',temp,dict(os.environ),2,limit=10000)
            self.assertEqual(value['state'],'outputLimit');self.assertLessEqual(len(value['stdout']),10000)
    def test_request_digest_and_exclusive_consumption(self):
        import hashlib
        with tempfile.TemporaryDirectory() as temp:
            file=Path(temp)/'request.json';rawdata=json.dumps(request()).encode();file.write_bytes(rawdata)
            args=['live_service','--request',str(file),'--approved-sha256','wrong']
            with patch.object(sys,'argv',args),contextlib.redirect_stdout(io.StringIO()):self.assertEqual(live.main(),1)
            self.assertFalse((file.parent/'consumed').exists())
            args[-1]=hashlib.sha256(rawdata).hexdigest()
            with patch.object(sys,'argv',args),patch.object(live,'execute',return_value=dict(state='complete',callsStarted=4)) as call,contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(live.main(),0);self.assertEqual(live.main(),1);self.assertEqual(call.call_count,1)
    def test_checkpoints_preserve_partial_attempts(self):
        with tempfile.TemporaryDirectory() as temp:
            result=live.execute(request(),Path(temp),FakeRunner(fail=1))
            self.assertEqual(json.loads((Path(temp)/'result.json').read_text()),result)
            self.assertEqual(result['turns'][0]['response'],'Answer-0');self.assertEqual(result['callsStarted'],2)


class SandboxBoundaryTests(unittest.TestCase):
    def test_process_profile_blocks_fixture_rewrite_rename_unlink_and_siblings(self):
        if sys.platform!='darwin':self.skipTest('macOS process sandbox only')
        with tempfile.TemporaryDirectory() as temp:
            home=Path(temp).resolve();(home/'.claude').mkdir();(home/'.codex').mkdir()
            target=home/'.claude.json';target.write_text('original')
            probe=subprocess.run(['/usr/bin/sandbox-exec','-p',live.sandbox_profile(home),'/usr/bin/true'],capture_output=True)
            if probe.returncode:self.skipTest('Nested process sandbox unavailable; run this fixture test on normal host')
            code='''from pathlib import Path
import sys,os
h=Path(sys.argv[1]); t=h/'.claude.json'
for op in [lambda:t.write_text('changed'), lambda:t.unlink(), lambda:(h/'.claude.json.next').write_text('temp'), lambda:(h/'.codex/config.toml').write_text('bad')]:
 try:op();raise RuntimeError('write allowed')
 except PermissionError:pass
(h/'.codex/installation_id').write_text('fixture-runtime-id')
(h/'.codex/tmp/arg0-macos').mkdir(parents=True)
(h/'allowed').write_text('control')
try:os.replace(h/'allowed',t);raise RuntimeError('rename allowed')
except PermissionError:pass
assert t.read_text()=='original'
'''
            result=subprocess.run(['/usr/bin/sandbox-exec','-p',live.sandbox_profile(home),sys.executable,'-c',code,str(home)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr);self.assertEqual(target.read_text(),'original')
    def test_claude_sign_in_renewal_locks_are_the_only_writable_claude_paths(self):
        # Claude Code takes ~/.claude/.oauth_refresh.lock (a directory), writes .oauth_refresh.lock.owner and the
        # legacy ~/.claude.lock while it renews its sign-in. Everything else under ~/.claude stays read-only.
        with tempfile.TemporaryDirectory() as temp:
            home=Path(temp).resolve();(home/'.claude').mkdir();(home/'.codex').mkdir()
            (home/'.claude.json').write_text('original');(home/'.claude/settings.json').write_text('original')
            probe=subprocess.run(['/usr/bin/sandbox-exec','-p',live.sandbox_profile(home),'/usr/bin/true'],capture_output=True)
            if probe.returncode:self.skipTest('Nested process sandbox unavailable; run this fixture test on normal host')
            code='''from pathlib import Path
import sys,os
h=Path(sys.argv[1]); c=h/'.claude'
for name in ['.oauth_refresh.lock','.hybrid_oauth_refresh.lock','.storage-write.lock']:
    lock=c/name; lock.mkdir(); os.utime(lock); lock.rmdir()
(c/'.oauth_refresh.lock.owner').write_text('{}'); (c/'.oauth_refresh.lock.owner').unlink()
legacy=h/'.claude.lock'; legacy.mkdir(); os.utime(legacy); legacy.rmdir()
for op in [lambda:(c/'settings.json').write_text('bad'), lambda:(h/'.claude.json').write_text('bad'),
           lambda:(c/'.oauth_refresh.lock.owner.tmp').write_text('x'), lambda:(c/'.oauth_refresh.lockx').mkdir(),
           lambda:(c/'plugins').mkdir(), lambda:(h/'.claude.lock.other').write_text('x'),
           lambda:(c/'.credentials.json').write_text('x'), lambda:(c/'.storage-write').mkdir()]:
 try:op();raise RuntimeError('write allowed')
 except PermissionError:pass
'''
            result=subprocess.run(['/usr/bin/sandbox-exec','-p',live.sandbox_profile(home),sys.executable,'-c',code,str(home)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stderr)
            self.assertEqual((home/'.claude.json').read_text(),'original');self.assertEqual((home/'.claude/settings.json').read_text(),'original')
