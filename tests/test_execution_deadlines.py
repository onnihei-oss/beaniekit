"""Offline boot-continuous deadline boundaries; no login/model/network calls."""
import json
import os
from pathlib import Path
import selectors
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'roundtable'))
import live_service as live
import team_turn as team

BOOT='00000000-0000-4000-8000-000000000001'
class Clock:
    def __init__(self): self.value=100
    def seconds(self):return self.value
    def nanos(self):return self.value*1_000_000_000

def auth(command):
    return dict(state='succeeded',exitCode=0,stderr='',stdout=(json.dumps(dict(loggedIn=True,authMethod='claude.ai',apiProvider='firstParty',subscriptionType='max')) if 'auth' in command else 'Logged in using ChatGPT'))
def answer(provider):
    text=json.dumps(dict(subtype='success',num_turns=1,result='A complete bounded answer',usage=dict(input_tokens=1,cache_creation_input_tokens=0,cache_read_input_tokens=0,output_tokens=2))) if provider=='claude' else '\n'.join(json.dumps(x) for x in [dict(type='item.completed',item=dict(type='agent_message',text='A complete bounded answer')),dict(type='turn.completed',usage=dict(input_tokens=1,output_tokens=2))])
    return dict(state='succeeded',exitCode=0,stdout=text,stderr='')
def turn_request(clock):
    return dict(version=1,provider='codex',model='gpt-fixture',executable=sys.executable,prompt='Simple BeanieKit planning?',timeout=15,deadlineNanoseconds=(clock.value+15)*1_000_000_000,bootSessionID=BOOT)
def legacy_request(clock):
    return dict(version=1,runID='fixture-run',sessionID='fixture-session',question='Simple BeanieKit planning?',objective='plan',claude=sys.executable,codex=sys.executable,maxCalls=4,tokenStop=1000,perCallSeconds=45,totalSeconds=180,deadlineNanoseconds=(clock.value+180)*1_000_000_000,bootSessionID=BOOT)

class ExecutionDeadlineTests(unittest.TestCase):
    def setUp(self):
        self.clock=Clock()
        self.stack=[patch.object(live,'continuous_nanoseconds',self.clock.nanos),patch.object(live,'boot_session_id',return_value=BOOT)]
        for p in self.stack:p.start();self.addCleanup(p.stop)
    def test_invalid_missing_expired_reboot_and_overflow_deadlines_never_start_authentication(self):
        changes=[{'deadlineNanoseconds':None},{'deadlineNanoseconds':True},{'deadlineNanoseconds':float('inf')},{'deadlineNanoseconds':2**64},{'deadlineNanoseconds':99_000_000_000},{'deadlineNanoseconds':116_000_000_000},{'bootSessionID':'previous-boot'},{'bootSessionID':None}]
        for change in changes:
            calls=[];request={**turn_request(self.clock),**change}
            with self.subTest(change=change),tempfile.TemporaryDirectory() as folder:
                with self.assertRaises(live.LiveError):team.execute(request,Path(folder),lambda *a:calls.append(a),clock=self.clock.seconds)
                self.assertEqual(calls,[]);self.assertEqual(list(Path(folder).iterdir()),[])
    def test_helper_startup_delay_cannot_renew_the_frozen_allowance(self):
        request=turn_request(self.clock);self.clock.value=116;calls=[]
        with tempfile.TemporaryDirectory() as folder:
            with self.assertRaises(live.LiveError):team.execute(request,Path(folder),lambda *a:calls.append(a),clock=self.clock.seconds)
        self.assertEqual(calls,[])
    def test_expiry_during_authentication_stops_before_inference(self):
        calls=[]
        def runner(command,*args):calls.append(command);self.clock.value=116;return auth(command)
        with tempfile.TemporaryDirectory() as folder:
            with self.assertRaises(team.TurnFailure) as failure:team.execute(turn_request(self.clock),Path(folder),runner,clock=self.clock.seconds)
            self.assertEqual(failure.exception.code,'timedOut')
        self.assertEqual(len(calls),1);self.assertIn('login',calls[0])
    def test_late_successful_authentication_is_rejected_even_with_overall_allowance_left(self):
        for legacy in [False,True]:
            calls=[]
            def runner(command,*args):
                calls.append(command);value=auth(command);value['deadlineExceeded']=True;return value
            with self.subTest(legacy=legacy),tempfile.TemporaryDirectory() as folder:
                if legacy:
                    result=live.execute(legacy_request(self.clock),Path(folder),runner,clock=self.clock.seconds)
                    self.assertEqual(result['state'],'failed');self.assertEqual(result['callsStarted'],0)
                else:
                    with self.assertRaises(team.TurnFailure) as error:team.execute(turn_request(self.clock),Path(folder),runner,clock=self.clock.seconds)
                    self.assertEqual(error.exception.code,'authenticationRejected')
                self.assertEqual(len(calls),1)
    def test_authentication_and_preparation_consume_the_same_turn_allowance(self):
        limits=[]
        def runner(command,prompt,directory,env,timeout):
            limits.append(timeout)
            if 'login' in command:self.clock.value+=5;return auth(command)
            self.assertEqual(timeout,10);return answer('codex')
        with tempfile.TemporaryDirectory() as folder:
            result=team.execute(turn_request(self.clock),Path(folder),runner,clock=self.clock.seconds)
        self.assertEqual(limits,[15,10]);self.assertFalse(result['deadlineExceeded'])
    def test_valid_late_turn_keeps_strict_protocol_response_and_known_usage(self):
        calls=[]
        def runner(command,*args):
            calls.append(command)
            if 'login' in command:return auth(command)
            self.clock.value=116;return answer('codex')
        with tempfile.TemporaryDirectory() as folder:
            result=team.execute(turn_request(self.clock),Path(folder),runner,clock=self.clock.seconds)
        self.assertTrue(result['deadlineExceeded']);self.assertEqual(result['tokens'],3);self.assertEqual(result['response'],'A complete bounded answer');self.assertEqual(len(calls),2)
    def test_late_malformed_or_partial_output_cannot_bypass_existing_protocol_checks(self):
        def runner(command,*args):
            if 'login' in command:return auth(command)
            self.clock.value=116;return dict(state='timedOut',exitCode=-15,stdout='partial reply',stderr='PRIVATE')
        with tempfile.TemporaryDirectory() as folder:
            with self.assertRaises(team.TurnFailure) as failure:team.execute(turn_request(self.clock),Path(folder),runner,clock=self.clock.seconds)
        self.assertEqual(failure.exception.code,'timedOut')
    def test_legacy_late_reply_stops_at_per_call_deadline_even_with_session_time_left(self):
        generated=[]
        def runner(command,prompt,*args):
            if 'auth' in command or 'login' in command:return auth(command)
            generated.append(prompt);self.clock.value=146;return answer('claude')
        with tempfile.TemporaryDirectory() as folder:
            result=live.execute(legacy_request(self.clock),Path(folder),runner,clock=self.clock.seconds)
            self.assertEqual(json.loads((Path(folder)/'result.json').read_text()),result)
        self.assertEqual(result['state'],'failed');self.assertEqual(len(generated),1);self.assertEqual(result['reportedTokens'],3)
        self.assertEqual(result['turns'][0]['state'],'succeeded');self.assertFalse(result['usageUnknown']);self.assertIn('deadline',result['error'])
    def test_legacy_auth_expiry_stops_before_other_auth_or_any_model(self):
        calls=[]
        def runner(command,*args):calls.append(command);self.clock.value=281;return auth(command)
        with tempfile.TemporaryDirectory() as folder:result=live.execute(legacy_request(self.clock),Path(folder),runner,clock=self.clock.seconds)
        self.assertEqual(len(calls),1);self.assertEqual(result['callsStarted'],0);self.assertEqual(result['state'],'failed')
    def test_expiry_during_final_checkpoint_cannot_become_complete(self):
        checkpoint=live.atomic_checkpoint;generated=[]
        def runner(command,prompt,*args):
            if 'auth' in command or 'login' in command:return auth(command)
            provider=live.ROLES[len(generated)][0];generated.append(prompt);return answer(provider)
        def save(path,value):
            checkpoint(path,value)
            if value.get('state')=='running' and len(value.get('turns',[]))==4 and all(x['state']=='succeeded' for x in value['turns']):self.clock.value=281
        with tempfile.TemporaryDirectory() as folder,patch.object(live,'atomic_checkpoint',save):
            result=live.execute(legacy_request(self.clock),Path(folder),runner,clock=self.clock.seconds)
        self.assertEqual(result['state'],'failed');self.assertEqual(result['reportedTokens'],12);self.assertEqual(len(generated),4)
        self.assertTrue(all(x['state']=='succeeded' for x in result['turns']));self.assertFalse(result['usageUnknown'])
    def test_post_eof_clock_check_marks_late_completed_process_without_discarding_output(self):
        actual=selectors.DefaultSelector;clock=self.clock
        class EndOfStreams:
            def __init__(self):self.real=actual()
            def get_map(self):
                value=self.real.get_map()
                if not value:clock.value=103
                return value
            def __getattr__(self,key):return getattr(self.real,key)
        with tempfile.TemporaryDirectory() as folder,patch.object(live.selectors,'DefaultSelector',EndOfStreams):
            value=live.bounded_process([sys.executable,'-c','print("complete fixture output")'],'',folder,dict(os.environ),2,clock=clock.seconds)
        self.assertTrue(value['deadlineExceeded']);self.assertIn('complete fixture output',value['stdout'])
        self.assertIn(value['state'],['succeeded','timedOut']) # exit/EOF can race; never falsely on-time
    def test_expired_absolute_transport_bound_refuses_even_a_fixture_process(self):
        with tempfile.TemporaryDirectory() as folder,patch.object(live.subprocess,'Popen') as launch:
            with self.assertRaises(live.LiveError):live.bounded_process([sys.executable,'-c','print("must not launch")'],'',folder,{},15,deadline=99,clock=self.clock.seconds)
            launch.assert_not_called()

if __name__=='__main__':unittest.main()
