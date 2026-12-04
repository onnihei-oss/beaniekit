"""Offline team routing fixtures: no real CLI/model/network calls."""
import contextlib
import importlib.util
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'roundtable'))
import team_turn as team
live=team.live

def request(provider='codex',model='gpt-fixture-a',**changes):
    value=dict(version=1,provider=provider,model=model,executable=sys.executable,prompt='A fixed planning question.',timeout=45)
    value.update(changes)
    value.update(deadlineNanoseconds=live.continuous_nanoseconds()+int(value['timeout'] if type(value['timeout']) is int and value['timeout']>0 else 45)*1_000_000_000,bootSessionID=live.boot_session_id())
    return value
def raw(text):return dict(stdout=text,stderr='',state='succeeded',exitCode=0)
class TeamTurnTests(unittest.TestCase):
    def run_turn(self,value,runner):
        with tempfile.TemporaryDirectory() as folder:return team.execute(value,Path(folder),runner)
    def test_selected_models_are_explicit_per_call_and_environment_has_no_api_routes(self):
        for provider,model in [('codex','gpt-fixture-a'),('codex','gpt-fixture-b'),('claude','claude-sonnet-fixture')]:
            calls=[]
            def runner(command,prompt,directory,env,timeout):
                calls.append(command)
                self.assertNotIn('OPENAI_API_KEY',env);self.assertNotIn('ANTHROPIC_API_KEY',env)
                if 'auth' in command:return raw(json.dumps(dict(loggedIn=True,authMethod='claude.ai',apiProvider='firstParty',subscriptionType='max')))
                if 'login' in command:return raw('Logged in using ChatGPT')
                self.assertEqual(command[command.index('--model')+1],model)
                if provider=='claude':return raw(json.dumps(dict(subtype='success',num_turns=1,result='Fixture answer',modelUsage={model:{}},usage=dict(input_tokens=1,cache_creation_input_tokens=0,cache_read_input_tokens=0,output_tokens=2))))
                return raw('\n'.join(json.dumps(x) for x in [dict(type='item.completed',item=dict(type='agent_message',text='Fixture answer')),dict(type='turn.completed',usage=dict(input_tokens=1,output_tokens=2))]))
            result=self.run_turn(request(provider,model),runner)
            self.assertEqual(result['response'],'Fixture answer');self.assertEqual(len(calls),2)
            self.assertEqual(result['model'],model if provider=='claude' else None)
    def test_invalid_model_provider_timeout_and_prompt_stop_before_any_invocation(self):
        for change in [dict(model='--model bad'),dict(model='gpt-a;touch x'),dict(model='https://example.invalid/model'),dict(provider='deepseek'),dict(provider='claude',model='fable'),dict(provider='claude',model='claude-fable-5'),dict(timeout=True),dict(timeout=0),dict(prompt='x'*60001)]:
            calls=[]
            with self.assertRaises(live.LiveError):self.run_turn(request(**change),lambda *args:calls.append(args))
            self.assertEqual(calls,[])
    def test_version_two_prompt_limit_is_200k_for_folder_code_context(self):
        self.assertEqual(team.V2_PROMPT_LIMIT,200_000);self.assertEqual(team.REQUEST_FILE_LIMITS,{1:120_000,2:480_000})
        for size in [200_001]:
            calls=[]
            with self.assertRaises(live.LiveError):self.run_turn(request(version=2,prompt='x'*size,timeout=60),lambda *args:calls.append(args))
            self.assertEqual(calls,[])
        # 200,000 bytes passes the prompt check and reaches the sign-in probe (which this fixture refuses).
        calls=[]
        def runner(command,*args):
            calls.append(command);return raw('not signed in')
        with self.assertRaises(live.LiveError):self.run_turn(request(version=2,prompt='x'*200_000,timeout=60),runner)
        self.assertEqual(len(calls),1)
    def test_api_auth_and_other_reported_claude_model_stop_without_fallback(self):
        for auth_ok in [True,False]:
            calls=[]
            def runner(command,*args):
                calls.append(command)
                if 'auth' in command:return raw(json.dumps(dict(loggedIn=True,authMethod='claude.ai' if auth_ok else 'api_key',apiProvider='firstParty',subscriptionType='max')))
                return raw(json.dumps(dict(subtype='success',num_turns=1,result='Wrong model',modelUsage={'claude-haiku-other':{}},usage={})))
            with self.assertRaises(live.LiveError):self.run_turn(request('claude','claude-sonnet-fixture'),runner)
            self.assertEqual(len(calls),2 if auth_ok else 1)
    def test_request_digest_and_exclusive_claim_prevent_replay_even_after_failure(self):
        import hashlib
        with tempfile.TemporaryDirectory() as folder:
            file=Path(folder)/'request.json';file.write_text(json.dumps(request()));digest=hashlib.sha256(file.read_bytes()).hexdigest()
            args=['team_turn.py','--request',str(file),'--approved-sha256',digest]
            with patch.object(sys,'argv',args),patch.object(team,'execute',side_effect=live.LiveError('Fixture failure')) as execute,contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(team.main(),1);self.assertEqual(team.main(),1);self.assertEqual(execute.call_count,1)
            self.assertTrue((Path(folder)/'consumed').is_file())
    def test_failure_categories_keep_account_text_out_of_app_output(self):
        for raw_value,message,expected in [
            (dict(state='timedOut',stdout='',stderr='private-account'), 'Provider failed','timedOut'),
            (dict(state='failed',stdout=json.dumps(dict(is_error=True,error=dict(type='rate_limit_error'))),stderr='private-account'), 'Provider failed','quotaOrBilling'),
            (dict(state='failed',stdout=json.dumps(dict(error=dict(code='invalid_model'))),stderr='private-account'), 'Provider failed','modelUnavailable'),
            (dict(state='failed',stdout='',stderr='unknown option --private-account'), 'Provider configuration was not accepted','configurationRejected'),
            (dict(state='succeeded',stdout='quota exceeded',stderr='private-account'), 'Claude turn or tool boundary was not satisfied','toolBoundary'),
            (dict(state='failed',stdout='quota exceeded',stderr='Invalid model private-account'), 'Provider failed','providerRejected'),
            (dict(state='succeeded',stdout=json.dumps(dict(result='quota exceeded')),stderr=''), 'Invalid reply','invalidReply')]:
            self.assertEqual(team.failure_code(raw_value,live.LiveError(message)),expected)
        with tempfile.TemporaryDirectory() as folder:
            import hashlib
            file=Path(folder)/'request.json';file.write_text(json.dumps(request()));digest=hashlib.sha256(file.read_bytes()).hexdigest()
            out=io.StringIO()
            with patch.object(sys,'argv',['team_turn.py','--request',str(file),'--approved-sha256',digest]),patch.object(team,'execute',side_effect=team.TurnFailure('quotaOrBilling')),contextlib.redirect_stdout(out):
                self.assertEqual(team.main(),1)
            value=json.loads(out.getvalue());self.assertEqual(value['errorCode'],'quotaOrBilling')
            self.assertNotIn('private-account',out.getvalue())
    def test_digest_mismatch_never_calls_execute(self):
        with tempfile.TemporaryDirectory() as folder:
            file=Path(folder)/'request.json';file.write_text(json.dumps(request()))
            with patch.object(sys,'argv',['team_turn.py','--request',str(file),'--approved-sha256','bad']),patch.object(team,'execute') as execute,contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(team.main(),1);execute.assert_not_called()

    def test_failed_invocation_diagnostics_are_sanitized_consumed_and_not_retried(self):
        import hashlib
        cases=[
            ('authentication',dict(state='failed',exitCode=1,stdout='PRIVATE_ACCOUNT',stderr='PRIVATE_PATH'), 'authenticationRejected',1),
            ('authentication',dict(state='timedOut',exitCode=-15,stdout='',stderr='PRIVATE_PATH'), 'timedOut',1),
            ('authentication',dict(state='succeeded',exitCode=0,stdout='PRIVATE_MALFORMED_JSON',stderr=''), 'authenticationRejected',1),
            ('reply',dict(state='failed',exitCode=2,stdout='',stderr="error: unknown option '--fixture-option'\n"),'configurationRejected',2),
            ('reply',dict(state='failed',exitCode=1,stdout=json.dumps(dict(is_error=True,error=dict(type='authentication_error',message='PRIVATE_ACCOUNT'))),stderr='PRIVATE_PATH'),'accessRejected',2),
            ('reply',dict(state='failed',exitCode=1,stdout='PRIVATE_ACCOUNT',stderr='PRIVATE_PATH'),'providerRejected',2),
            ('reply',dict(state='timedOut',exitCode=-15,stdout='',stderr='PRIVATE_PATH'),'timedOut',2),
        ]
        for phase,failed,code,count in cases:
            with self.subTest(phase=phase,code=code),tempfile.TemporaryDirectory() as folder:
                root=Path(folder);file=root/'request.json';file.write_text(json.dumps(request('claude','claude-opus-fixture')))
                digest=hashlib.sha256(file.read_bytes()).hexdigest();calls=[]
                def runner(command,*args):
                    calls.append(command)
                    if 'auth' in command and phase!='authentication':
                        return raw(json.dumps(dict(loggedIn=True,authMethod='claude.ai',apiProvider='firstParty',subscriptionType='max')))
                    return failed
                out=io.StringIO();team_execute=team.execute
                with patch.object(sys,'argv',['team_turn.py','--request',str(file),'--approved-sha256',digest]),patch.object(team,'execute',wraps=lambda value,path:team_execute(value,path,runner)),contextlib.redirect_stdout(out):
                    self.assertEqual(team.main(),1)
                    first=json.loads(out.getvalue());out.seek(0);out.truncate()
                    self.assertEqual(team.main(),1)
                self.assertEqual(first['errorCode'],code)
                self.assertEqual(first['diagnostic'],dict(version=1,phase=phase,state=failed['state'],exitCode=failed['exitCode'],stdoutPresent=bool(failed['stdout']),stderrPresent=bool(failed['stderr'])))
                self.assertNotIn('PRIVATE_',json.dumps(first));self.assertEqual(len(calls),count)
                self.assertFalse((root/'reply.json').exists())
                self.assertEqual({p.name for p in root.iterdir()},{'request.json','consumed','empty','provider-runtime'})
                for path in root.rglob('*'):
                    if path.is_file():self.assertNotIn('PRIVATE_',path.read_text())

    def test_prose_and_malformed_diagnostic_values_cannot_select_or_export_a_cause(self):
        for value in [dict(state='failed',stdout='PRIVATE_ACCOUNT',stderr="error: unknown option '--x'"),
                      dict(state='failed',stdout='',stderr='A model says unknown option --x is wrong'),
                      dict(state='succeeded',stdout='',stderr="error: unknown option '--x'")]:
            self.assertEqual(team.failure_code(value,live.LiveError('Provider failed')),'providerRejected' if value['state']=='failed' else 'invalidReply')
        self.assertEqual(team.diagnostic(dict(state='PRIVATE_ACCOUNT',exitCode=True,stdout='PRIVATE_REPLY',stderr='PRIVATE_PATH'),'reply'),
                         dict(version=1,phase='reply',state='unreported',exitCode=None,stdoutPresent=True,stderrPresent=True))
        for code in [dict(code='authentication_error'),dict(type='permission_error')]:
            self.assertEqual(team.failure_code(dict(state='failed',stdout=json.dumps(dict(error=code))),live.LiveError('Provider failed')),'accessRejected')

    def test_claude_error_result_retains_only_protocol_enums_counts_and_status(self):
        data=dict(type='result',subtype='success',is_error=True,api_error_status=429,num_turns=0,
                  stop_reason='end_turn',terminal_reason='api_error',errors=['PRIVATE_ACCOUNT',{'PRIVATE_KEY':'PRIVATE_PATH'}],
                  permission_denials=[{'tool_name':'PRIVATE_TOOL','tool_input':'PRIVATE_INPUT'}],
                  result='PRIVATE_PROVIDER_TEXT',session_id='PRIVATE_ID',modelUsage={'PRIVATE_MODEL':{}},usage={'PRIVATE_USAGE':1})
        value=dict(state='failed',exitCode=1,stdout=json.dumps(data),stderr='PRIVATE_STDERR')
        diagnostic=team.diagnostic(value,'reply',provider='claude')
        self.assertEqual(diagnostic['providerResult'],dict(kind='claudeResult',subtype='success',isError=True,apiErrorStatus=429,numTurns=0,
                         stopReason='end_turn',terminalReason='api_error',errorCount=2,permissionDenied=True))
        self.assertNotIn('PRIVATE_',json.dumps(diagnostic))
        self.assertNotIn('providerResult',team.diagnostic(value,'authentication',provider='claude'))
        self.assertEqual(team.failure_code(value,live.LiveError('Provider failed'),provider='claude'),'toolBoundary')
        data['permission_denials']=[];value['stdout']=json.dumps(data)
        self.assertEqual(team.failure_code(value,live.LiveError('Provider failed'),provider='claude'),'quotaOrBilling')

    def test_claude_result_metadata_rejects_wrong_types_unknown_values_and_non_results(self):
        base=dict(type='result',subtype='success',is_error=True)
        for change in [dict(type='PRIVATE_TYPE'),dict(subtype='PRIVATE_SUBTYPE'),dict(subtype=[]),dict(is_error='PRIVATE_BOOL'),dict(is_error=1)]:
            self.assertIsNone(team.claude_result(dict(stdout=json.dumps(dict(base,**change)))))
        for value in ['', 'PRIVATE_TEXT', '[]', 'null', '{}', '{"result":"PRIVATE_TEXT"}']:
            self.assertIsNone(team.claude_result(dict(stdout=value)))
        for invalid in [True,'PRIVATE',429.0,-1,1000000,[],{}]:
            value=dict(base,api_error_status=invalid,num_turns=invalid,stop_reason='PRIVATE_STOP',terminal_reason='PRIVATE_TERMINAL',
                       errors='PRIVATE_ERRORS',permission_denials={'PRIVATE_DENIAL':'PRIVATE_PATH'})
            result=team.claude_result(dict(stdout=json.dumps(value)))
            for key in ['apiErrorStatus','numTurns','stopReason','terminalReason','errorCount','permissionDenied']:self.assertIsNone(result[key])
            self.assertNotIn('PRIVATE',json.dumps(result))

    def test_claude_protocol_categories_do_not_guess_from_prose_or_turn_count(self):
        base=dict(type='result',subtype='success',is_error=True,terminal_reason='api_error',num_turns=0)
        for status,code in [(401,'accessRejected'),(403,'accessRejected'),(402,'quotaOrBilling'),(429,'quotaOrBilling'),(400,'providerRejected'),(404,'providerRejected'),(500,'providerRejected'),(529,'providerRejected')]:
            with self.subTest(status=status):
                value=dict(state='failed',stdout=json.dumps(dict(base,api_error_status=status)))
                self.assertEqual(team.failure_code(value,live.LiveError('Provider failed'),provider='claude'),code)
        for subtype,code in [('error_max_turns','turnLimit'),('error_max_budget_usd','providerBudget'),('error_max_structured_output_retries','invalidReply'),('error_during_execution','providerRejected')]:
            value=dict(state='failed',stdout=json.dumps(dict(base,subtype=subtype,terminal_reason=None)))
            self.assertEqual(team.failure_code(value,live.LiveError('Provider failed'),provider='claude'),code)
        value=dict(state='failed',stdout=json.dumps(dict(base,api_error_status=401,stop_reason='refusal')))
        self.assertEqual(team.failure_code(value,live.LiveError('Provider failed'),provider='claude'),'providerRefusal')
        for changes in [dict(is_error=False,api_error_status=429),dict(api_error_status='429',result='HTTP 401 PRIVATE_ACCOUNT'),dict(result='HTTP 429 quota exceeded PRIVATE_ACCOUNT',errors=['HTTP 401'])]:
            value=dict(state='failed',stdout=json.dumps(dict(base,**changes)))
            self.assertEqual(team.failure_code(value,live.LiveError('Provider failed'),provider='claude'),'providerRejected')
        value=dict(state='timedOut',stdout=json.dumps(dict(base,api_error_status=401)))
        self.assertEqual(team.failure_code(value,live.LiveError('Provider failed'),provider='claude'),'timedOut')

    def test_codex_failure_cannot_impersonate_a_claude_protocol_result(self):
        for subtype in ['success','error_max_turns','error_max_budget_usd']:
            calls=[]
            def runner(command,*args):
                calls.append(command)
                if 'login' in command:return raw('Logged in using ChatGPT')
                return dict(state='failed',exitCode=1,stdout=json.dumps(dict(type='result',subtype=subtype,is_error=True,
                            api_error_status=429,terminal_reason='api_error',num_turns=0,result='PRIVATE_RESULT')),stderr='')
            with self.subTest(subtype=subtype),self.assertRaises(team.TurnFailure) as caught:
                self.run_turn(request(),runner)
            self.assertEqual(caught.exception.code,'providerRejected')
            self.assertNotIn('providerResult',caught.exception.diagnostic)
            self.assertEqual(caught.exception.diagnostic['phase'],'reply');self.assertEqual(len(calls),2)

    LIMIT_LINES=['{"type":"thread.started","thread_id":"t"}',
        '{"type":"item.completed","item":{"id":"item_0","type":"error","message":"Code Mode is unavailable in this session."}}',
        '{"type":"error","message":"You\u2019ve hit your usage limit. Upgrade to Pro (https://example.invalid) or try again at Nov 24th, 2026 5:05 PM."}',
        '{"type":"turn.failed","error":{"message":"You\u2019ve hit your usage limit. Upgrade to Pro (https://example.invalid) or try again at Nov 24th, 2026 5:05 PM."}}']

    def failed_turn(self,lines,version=2,provider='codex'):
        def runner(command,*args):
            if 'login' in command:return raw('Logged in using ChatGPT')
            return dict(state='failed',exitCode=1,stdout='\n'.join(lines),stderr='')
        with self.assertRaises(team.TurnFailure) as caught:self.run_turn(request(provider=provider,version=version),runner)
        return caught.exception

    def test_codex_usage_limit_events_pause_as_quota_and_never_copy_the_message(self):
        failure=self.failed_turn(self.LIMIT_LINES)
        self.assertEqual(failure.code,'quotaOrBilling')
        self.assertNotIn('usage limit',json.dumps(failure.diagnostic))
        self.assertNotIn('Nov 24th',json.dumps(failure.diagnostic))
        self.assertEqual(self.failed_turn(self.LIMIT_LINES[3:]).code,'quotaOrBilling')
        self.assertEqual(self.failed_turn(self.LIMIT_LINES[:2]+["You've hit your usage limit"]).code,'providerRejected')
        ascii_line='{"type":"error","message":"You\'ve hit your usage limit. Try later."}'
        self.assertEqual(self.failed_turn([ascii_line]).code,'quotaOrBilling')
        rate='{"type":"turn.failed","error":{"message":"Provider rate limit exceeded"}}'
        self.assertEqual(self.failed_turn([rate]).code,'rateLimited')
        self.assertEqual(self.failed_turn([rate]+self.LIMIT_LINES).code,'quotaOrBilling')

    def test_codex_usage_limit_reset_time_is_parsed_into_a_timestamp_only(self):
        import datetime
        failure=self.failed_turn(self.LIMIT_LINES)
        expected=datetime.datetime(2026,11,24,17,5).astimezone().isoformat(timespec='seconds')
        self.assertEqual(failure.resets_at,expected)
        self.assertIsNone(team.codex_reset_at(dict(stdout='{"type":"error","message":"You\u2019ve hit your usage limit. Try later."}')))
        am='{"type":"error","message":"You\u2019ve hit your usage limit. Or try again at Jan 2nd, 2027 12:30 AM."}'
        self.assertEqual(team.codex_reset_at(dict(stdout=am)),datetime.datetime(2027,1,2,0,30).astimezone().isoformat(timespec='seconds'))
        agent='{"type":"item.completed","item":{"type":"agent_message","text":"You\u2019ve hit your usage limit. or try again at Nov 24th, 2026 5:05 PM."}}'
        self.assertIsNone(team.codex_reset_at(dict(stdout=agent)), 'agent text is never read')
        self.assertIsNone(self.failed_turn(self.LIMIT_LINES,version=1).resets_at)
        # Same-day form: today if still ahead, tomorrow if already past.
        today='{"type":"error","message":"You\u2019ve hit your usage limit. Upgrade to Pro or try again at 5:05 PM."}'
        morning=datetime.datetime(2026,11,24,9,0).astimezone()
        self.assertEqual(team.codex_reset_at(dict(stdout=today),now=morning),datetime.datetime(2026,11,24,17,5).astimezone().isoformat(timespec='seconds'))
        evening=datetime.datetime(2026,11,24,18,0).astimezone()
        self.assertEqual(team.codex_reset_at(dict(stdout=today),now=evening),datetime.datetime(2026,11,25,17,5).astimezone().isoformat(timespec='seconds'))

    def test_codex_limit_text_in_agent_messages_or_code_mode_errors_is_not_a_limit(self):
        agent='{"type":"item.completed","item":{"id":"item_1","type":"agent_message","text":"You\u2019ve hit your usage limit and a rate limit"}}'
        codemode=self.LIMIT_LINES[1]
        self.assertEqual(self.failed_turn([agent,codemode]).code,'providerRejected')
        self.assertEqual(self.failed_turn(['not json',agent]).code,'providerRejected')

    def test_usage_limit_classification_is_codex_version_2_only(self):
        self.assertEqual(self.failed_turn(self.LIMIT_LINES,version=1).code,'providerRejected')
        self.assertEqual(team.failure_code(dict(state='failed',stdout='\n'.join(self.LIMIT_LINES)),live.LiveError('x'),'claude',2),'providerRejected')

    def test_main_emits_safe_claude_result_once_without_raw_sidecar_or_retry(self):
        import hashlib
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder);file=root/'request.json';file.write_text(json.dumps(request('claude','claude-opus-fixture')))
            digest=hashlib.sha256(file.read_bytes()).hexdigest();calls=[]
            def runner(command,*args):
                calls.append(command)
                if 'auth' in command:return raw(json.dumps(dict(loggedIn=True,authMethod='claude.ai',apiProvider='firstParty',subscriptionType='max')))
                return dict(state='failed',exitCode=1,stdout=json.dumps(dict(type='result',subtype='success',is_error=True,api_error_status=429,
                            terminal_reason='api_error',num_turns=0,result='PRIVATE_RESULT',errors=['PRIVATE_ERROR'],session_id='PRIVATE_ID')),stderr='PRIVATE_STDERR')
            out=io.StringIO();execute=team.execute
            with patch.object(sys,'argv',['team_turn.py','--request',str(file),'--approved-sha256',digest]),patch.object(team,'execute',wraps=lambda value,path:execute(value,path,runner)),contextlib.redirect_stdout(out):
                self.assertEqual(team.main(),1);value=json.loads(out.getvalue());out.seek(0);out.truncate();self.assertEqual(team.main(),1)
            self.assertEqual(value['errorCode'],'quotaOrBilling')
            self.assertEqual(value['diagnostic']['providerResult'],dict(kind='claudeResult',subtype='success',isError=True,apiErrorStatus=429,numTurns=0,
                             stopReason=None,terminalReason='api_error',errorCount=1,permissionDenied=None))
            self.assertNotIn('PRIVATE_',json.dumps(value));self.assertEqual(len(calls),2)
            self.assertEqual({p.name for p in root.iterdir()},{'request.json','consumed','empty','provider-runtime'})

if __name__=='__main__':unittest.main()
