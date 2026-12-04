"""Offline OpenRouter turn fixtures: fake opener / fake runner, no network, no real key."""
import contextlib
import email.utils
import hashlib
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import time
import unittest
import urllib.error
from unittest.mock import patch

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'roundtable'))
import api_turn as api
live=api.live
KEY='sk-or-v1-FAKEKEYFORTESTS0123456789'
SESSION='123e4567-e89b-42d3-a456-426614174000'

def request(**changes):
    value=dict(version=1,provider='openrouter',model='anthropic/claude-sonnet-4.5',prompt='A question.',system='Rules.',timeout=45,
               effort='medium',maxReplyBytes=4000,maxOutputTokens=1000,sessionID=SESSION,zdr=True)
    value.update(changes)
    value.update(deadlineNanoseconds=live.continuous_nanoseconds()+45*1_000_000_000,bootSessionID=live.boot_session_id())
    return value

class Response:
    def __init__(self,status=200,body=None,headers=None):
        self.status=status;self.headers=headers or {};self._raw=body if isinstance(body,bytes) else json.dumps(body).encode()
    def read(self,n=-1):return self._raw[:n] if n>=0 else self._raw
    def __enter__(self):return self
    def __exit__(self,*a):return False

class Opener:
    """Scripted responses per URL suffix; HTTP errors raised like urllib does."""
    def __init__(self,key=None,chat=None,exc=None):
        self.key=key if key is not None else Response(200,{'data':{'is_free_tier':False,'limit_remaining':12.5,'usage_monthly':3}})
        self.chat=chat if chat is not None else Response(200,good());self.exc=exc;self.calls=[]
    def open(self,req,timeout=None):
        self.calls.append((req.full_url,req.get_method(),dict(req.header_items()),req.data,timeout))
        item=self.key if req.full_url.endswith('/key') else self.chat
        if req.full_url.endswith('/chat/completions') and self.exc:raise self.exc
        if isinstance(item,Response) and item.status!=200:
            raise urllib.error.HTTPError(req.full_url,item.status,'x',item.headers,io.BytesIO(item._raw))
        return item

def good(**changes):
    value={'model':'anthropic/claude-sonnet-4.5','choices':[{'message':{'content':'Answer.'}}],
           'usage':{'prompt_tokens':10,'completion_tokens':5,'cost':0.0123,'completion_tokens_details':{'reasoning_tokens':2},'prompt_tokens_details':{'cached_tokens':3}}}
    value.update(changes);return value

def chat_error(status,body=None,headers=None):return Response(status,body if body is not None else {'error':{'message':'SECRET PROVIDER TEXT'}},headers)

class ValidationTests(unittest.TestCase):
    def rejects(self,**change):
        with self.assertRaises(live.LiveError):api.validate_request(request(**change))
    def test_valid_and_batch(self):
        api.validate_request(request());api.validate_request(request(model='openai/gpt-5.1:batch'));api.validate_request(request(system=None))
    def test_models(self):
        for model in ['x/y:free','~anthropic/claude-sonnet-latest','Anthropic/claude','anthropic','a/b/c','a/b:other','/b','a/','anthropic/claude sonnet',7,'openrouter/auto','openrouter/auto:batch','openrouter/x']:self.rejects(model=model)
    def test_bounds(self):
        for change in [dict(prompt=''),dict(prompt='x'*200_001),dict(system='x'*4001),dict(system=3),dict(timeout=0),dict(timeout=601),dict(timeout=True),
                       dict(effort='max'),dict(effort=None),dict(maxReplyBytes=0),dict(maxReplyBytes=40_001),dict(maxOutputTokens=63),dict(maxOutputTokens=16_001),
                       dict(sessionID='nope'),dict(zdr='yes'),dict(version=2),dict(version=True),dict(provider='claude')]:self.rejects(**change)
        for change in [dict(prompt='x'*120_001),dict(prompt='x'*200_000),dict(timeout=600),dict(maxReplyBytes=40_000),dict(maxOutputTokens=64),dict(maxOutputTokens=16_000)]:api.validate_request(request(**change))

class WorkerTests(unittest.TestCase):
    def work(self,opener,**change):return api.worker_main(request(**change),KEY,opener)
    def test_success_extracts_usage(self):
        opener=Opener();result=self.work(opener)
        self.assertEqual(result,dict(response='Answer.',model='anthropic/claude-sonnet-4.5',tokens=15,inputTokens=10,outputTokens=5,reasoningTokens=2,cachedTokens=3,
                                      costUSD=0.0123,keyLimitRemaining=12.5,keyUsageMonthly=3.0))
        self.assertEqual([c[1] for c in opener.calls],['GET','POST'])
    def test_request_body_and_headers(self):
        opener=Opener();self.work(opener,zdr=False);url,method,headers,data,timeout=opener.calls[1]
        body=json.loads(data);self.assertEqual(url,'https://openrouter.ai/api/v1/chat/completions');self.assertEqual(timeout,45)
        self.assertEqual(body['provider'],{'data_collection':'deny','zdr':False,'allow_fallbacks':False})
        self.assertEqual(body['messages'],[{'role':'system','content':'Rules.'},{'role':'user','content':'A question.'}])
        self.assertEqual((body['max_tokens'],body['reasoning'],body['session_id']),(1000,{'effort':'medium'},SESSION))
        self.assertEqual(headers['X-title'],'BeanieKit');self.assertEqual(headers['Authorization'],'Bearer '+KEY);self.assertEqual(headers['Content-type'],'application/json')
        opener=Opener();self.work(opener,zdr=True);self.assertTrue(json.loads(opener.calls[1][3])['provider']['zdr'])
    def test_auth_step_failures_stop_before_chat(self):
        for key in [Response(401,{}),Response(403,{}),Response(200,{'data':{'is_free_tier':True}}),Response(200,{'data':{}}),Response(200,[]),Response(200,b'not json')]:
            opener=Opener(key=key);self.assertEqual(self.work(opener),{'errorCode':'authenticationRejected'});self.assertEqual(len(opener.calls),1)
        opener=Opener(key=Response(200,{'data':{'is_free_tier':False}}))
        self.assertIsNone(self.work(opener)['keyLimitRemaining'])
    def test_key_check_failures_that_are_not_sign_in_problems_keep_their_own_code(self):
        cases=[(Response(429,{},{'Retry-After':'30'}),{'errorCode':'rateLimited','retryAfterSeconds':30}),
               (Response(500,{}),{'errorCode':'providerRejected'}),(Response(503,{}),{'errorCode':'providerRejected'}),
               (Response(404,{}),{'errorCode':'providerRejected'}),(Response(200,b'x'*(api.MAX_BODY+5)),{'errorCode':'invalidReply'})]
        for key,expected in cases:
            opener=Opener(key=key);self.assertEqual(self.work(opener),expected);self.assertEqual(len(opener.calls),1)
        class Down:
            def open(self,*a,**k):raise urllib.error.URLError('connection refused')
        self.assertEqual(api.worker_main(request(),KEY,Down()),{'errorCode':'providerRejected'})
    def test_auth_timeout(self):
        class Slow:
            def open(self,*a,**k):raise TimeoutError()
        self.assertEqual(api.worker_main(request(),KEY,Slow()),{'errorCode':'timedOut'})
    def test_error_mapping(self):
        cases=[(402,'quotaOrBilling'),(403,'quotaOrBilling'),(401,'accessRejected'),(404,'modelUnavailable'),(400,'providerRejected'),(500,'providerRejected'),(302,'providerRejected')]
        for status,code in cases:self.assertEqual(self.work(Opener(chat=chat_error(status))),{'errorCode':code},status)
        self.assertEqual(self.work(Opener(chat=chat_error(400,{'error':{'message':'No endpoints found for x'}}))),{'errorCode':'modelUnavailable'})
    def test_rate_limit_retry_after(self):
        self.assertEqual(self.work(Opener(chat=chat_error(429,headers={'Retry-After':'30'}))),{'errorCode':'rateLimited','retryAfterSeconds':30})
        self.assertEqual(self.work(Opener(chat=chat_error(429))),{'errorCode':'rateLimited','retryAfterSeconds':None})
        self.assertEqual(self.work(Opener(chat=chat_error(429,headers={'Retry-After':'999999'})))['retryAfterSeconds'],86400)
        date=email.utils.formatdate(time.time()+120,usegmt=True)
        self.assertIn(self.work(Opener(chat=chat_error(429,headers={'Retry-After':date})))['retryAfterSeconds'],range(118,122))
        past=email.utils.formatdate(time.time()-500,usegmt=True)
        self.assertEqual(api.retry_after(past),0);self.assertIsNone(api.retry_after('garbage'));self.assertEqual(api.retry_after('0'),0)
    def test_timeout_during_chat(self):
        self.assertEqual(self.work(Opener(exc=TimeoutError())),{'errorCode':'timedOut'})
        self.assertEqual(self.work(Opener(exc=urllib.error.URLError(TimeoutError()))),{'errorCode':'timedOut'})
        self.assertEqual(self.work(Opener(exc=urllib.error.URLError('dns'))),{'errorCode':'providerRejected'})
    def test_invalid_and_unknown_usage(self):
        for body in [{'model':'a/b'},{'model':'a/b','choices':[]},{'model':'a/b','choices':[{'message':{'content':None}}]},{'choices':[{'message':{'content':'x'}}],'usage':{'cost':1}},[]]:
            self.assertEqual(self.work(Opener(chat=Response(200,body))),{'errorCode':'invalidReply'})
        for usage in [None,{},{'cost':'1'},{'cost':None},{'cost':True},{'cost':-1}]:
            self.assertEqual(self.work(Opener(chat=Response(200,good(usage=usage)))),{'errorCode':'usageUnknown'})
    def test_length_finish_and_billed_rejections_carry_numeric_usage(self):
        cut=good(choices=[{'message':{'content':'partial'},'finish_reason':'length'}])
        self.assertEqual(self.work(Opener(chat=Response(200,cut))),{'errorCode':'outputLimit','costUSD':0.0123,'inputTokens':10,'outputTokens':5})
        empty=good(choices=[{'message':{'content':''},'finish_reason':'length'}])
        self.assertEqual(self.work(Opener(chat=Response(200,empty)))['errorCode'],'outputLimit')
        stopped=good(choices=[{'message':{'content':'ok'},'finish_reason':'stop'}])
        self.assertIn('response',self.work(Opener(chat=Response(200,stopped))))
        unknown=self.work(Opener(chat=Response(200,good(usage={'prompt_tokens':7,'completion_tokens':3}))))
        self.assertEqual(unknown,{'errorCode':'usageUnknown','inputTokens':7,'outputTokens':3})
        self.assertEqual(self.work(Opener(chat=Response(200,good(usage={'cost':'x','prompt_tokens':True})))),{'errorCode':'usageUnknown'})
    def test_oversize_body_rejected(self):
        self.assertEqual(self.work(Opener(chat=Response(200,b'x'*(api.MAX_BODY+5)))),{'errorCode':'invalidReply'})
    def test_provider_text_never_echoed(self):
        for status in (400,401,402,404,429,500):
            self.assertNotIn('SECRET',json.dumps(self.work(Opener(chat=chat_error(status)))))
    def test_redirects_refused(self):
        handler=api.NoRedirect();self.assertIsNone(handler.redirect_request(None,None,302,'Found',{},'https://evil.example/'))
        with self.assertRaises(live.LiveError):api.http_call(Opener(),'https://evil.example/x',KEY,5)

def fake_runner(stdout,state='succeeded',log=None):
    def runner(command,prompt,directory,env,timeout,**kw):
        if log is not None:log.append((command,prompt,env,timeout))
        return dict(stdout=stdout if isinstance(stdout,str) else json.dumps(stdout),stderr='',state=state,exitCode=0)
    return runner
OK=dict(response='Answer.',model='anthropic/claude-sonnet-4.5',tokens=15,inputTokens=10,outputTokens=5,reasoningTokens=2,cachedTokens=3,costUSD=0.0123,keyLimitRemaining=12.5,keyUsageMonthly=3.0)

class ParentTests(unittest.TestCase):
    def execute(self,value,runner):
        with tempfile.TemporaryDirectory() as folder:return api.execute(value,Path(folder),KEY,runner)
    def test_command_and_environment(self):
        log=[];reply=self.execute(request(),fake_runner(OK,log=log));command,prompt,env,timeout=log[0]
        self.assertEqual(command[:2],['/usr/bin/sandbox-exec','-p']);self.assertEqual(command[4:6],['-I','-B']);self.assertEqual(command[-1],'--worker')
        self.assertEqual(command[3],sys.executable);self.assertEqual(json.loads(prompt)['model'],'anthropic/claude-sonnet-4.5')
        self.assertEqual(set(env)-{api.KEY_VARIABLE},set(live.clean_environment()));self.assertEqual(env[api.KEY_VARIABLE],KEY)
        self.assertNotIn(KEY,json.dumps(command)+prompt);self.assertEqual(reply['warnings'],[]);self.assertEqual(reply['costUSD'],0.0123)
    def test_failures(self):
        cases=[(dict(errorCode='rateLimited',retryAfterSeconds=9),'rateLimited',9),(dict(errorCode='weird'),'providerRejected',None),('garbage','providerRejected',None),
               (dict(OK,model='openai/other'),'modelMismatch',None),(dict(OK,response='x'*4001),'outputLimit',None),(dict(OK,costUSD=None),'invalidReply',None)]
        for out,code,wait in cases:
            with self.assertRaises(api.TurnFailure) as caught:self.execute(request(),fake_runner(out))
            self.assertEqual((caught.exception.code,caught.exception.retry_after),(code,wait))
        for state,code in (('timedOut','timedOut'),('outputLimit','outputLimit')):
            with self.assertRaises(api.TurnFailure) as caught:self.execute(request(),fake_runner('',state))
            self.assertEqual(caught.exception.code,code)
    def test_billed_rejections_keep_cost_and_tokens(self):
        for out,code in ((dict(OK,model='openai/other'),'modelMismatch'),(dict(OK,response='x'*4001),'outputLimit')):
            with self.assertRaises(api.TurnFailure) as caught:self.execute(request(),fake_runner(out))
            self.assertEqual((caught.exception.code,caught.exception.billing),(code,{'costUSD':0.0123,'inputTokens':10,'outputTokens':5}))
        with self.assertRaises(api.TurnFailure) as caught:self.execute(request(),fake_runner(dict(errorCode='usageUnknown',inputTokens=7,outputTokens=3,costUSD=-1)))
        self.assertEqual(caught.exception.billing,{'inputTokens':7,'outputTokens':3})
    def test_model_match_rules(self):
        for requested,reported,ok in [('a/b','a/b',True),('a/b','a/b-20250101',True),('a/b:batch','a/b',True),('a/b:batch','a/b:batch',True),('a/b','a/bc',False),('a/b','x/b',False)]:
            self.assertEqual(api.model_matches(requested,reported),ok,(requested,reported))
        self.execute(request(model='a/b:batch'),fake_runner(dict(OK,model='a/b')))
    def test_invalid_request_stops_before_runner(self):
        log=[]
        with self.assertRaises(live.LiveError):self.execute(request(model='x/y:free'),fake_runner(OK,log=log))
        self.assertEqual(log,[])

class MainTests(unittest.TestCase):
    def run_main(self,folder,value,digest=None,runner=None,key=KEY):
        file=Path(folder)/'request.json'
        if not file.exists():file.write_text(json.dumps(value))
        digest=digest or hashlib.sha256(file.read_bytes()).hexdigest()
        env={k:v for k,v in os.environ.items() if k!=api.KEY_VARIABLE}
        if key is not None:env[api.KEY_VARIABLE]=key
        out=io.StringIO();err=io.StringIO()
        with patch.dict(os.environ,env,clear=True),patch.object(sys,'argv',['api_turn.py','--request',str(file),'--approved-sha256',digest]),contextlib.redirect_stdout(out),contextlib.redirect_stderr(err):
            code=api.main(runner or fake_runner(OK))
        return code,out.getvalue(),err.getvalue()
    def everything(self,folder,*streams):
        text=''.join(streams)
        for path in Path(folder).rglob('*'):
            if path.is_file():text+=path.read_text()
        return text
    def test_success_writes_reply_and_hides_key(self):
        with tempfile.TemporaryDirectory() as folder:
            code,out,err=self.run_main(folder,request(),runner=fake_runner(dict(OK,response='leak '+KEY)))
            self.assertEqual((code,json.loads(out)),(0,{'state':'complete'}))
            reply=json.loads((Path(folder)/'reply.json').read_text());self.assertEqual(reply['response'],'leak [redacted]')
            self.assertEqual(reply['warnings'],[]);self.assertNotIn(KEY,self.everything(folder,out,err))
    def test_digest_mismatch_and_replay(self):
        with tempfile.TemporaryDirectory() as folder:
            code,out,_=self.run_main(folder,request(),digest='0'*64);self.assertEqual(code,1);self.assertEqual(json.loads(out)['errorCode'],'requestRejected')
            self.assertFalse((Path(folder)/'consumed').exists())
            self.assertEqual(self.run_main(folder,request())[0],0)
            code,out,_=self.run_main(folder,request());self.assertEqual(code,1);self.assertEqual(json.loads(out)['errorCode'],'requestRejected')
    def test_key_absent_or_malformed_stops_before_any_run(self):
        for key in [None,'','sk-xx-123','sk-or-'+'a'*200,'sk-or-bad key','sk-or-béd']:
            calls=[]
            with tempfile.TemporaryDirectory() as folder:
                code,out,err=self.run_main(folder,request(),runner=fake_runner(OK,log=calls),key=key)
                self.assertEqual((code,calls),(1,[]));self.assertEqual(json.loads(out)['errorCode'],'authenticationRejected')
                self.assertFalse((Path(folder)/'consumed').exists())
                if key:self.assertNotIn(key,out+err)
    def test_failure_output_is_sanitised_and_rate_limit_carries_wait(self):
        with tempfile.TemporaryDirectory() as folder:
            code,out,err=self.run_main(folder,request(),runner=fake_runner(dict(errorCode='rateLimited',retryAfterSeconds=77)))
            self.assertEqual(json.loads(out),{'error':api.FAILURE,'errorCode':'rateLimited','retryAfterSeconds':77});self.assertFalse((Path(folder)/'reply.json').exists())
    def test_failure_line_includes_numeric_billing_and_request_cap_matches_team_turn(self):
        with tempfile.TemporaryDirectory() as folder:
            code,out,err=self.run_main(folder,request(),runner=fake_runner(dict(OK,response='x'*4001)))
            self.assertEqual(json.loads(out),{'error':api.FAILURE,'errorCode':'outputLimit','costUSD':0.0123,'inputTokens':10,'outputTokens':5})
        self.assertEqual(api.REQUEST_FILE_LIMIT,480_000);self.assertEqual(api.MAX_PROMPT_BYTES,200_000)
        # Folder code context: a 200,000-byte prompt whose escapes double it still fits the request file.
        with tempfile.TemporaryDirectory() as folder:
            file=Path(folder)/'request.json';file.write_text(json.dumps(request(prompt='"'*200_000,system='y'*3000))+' '*60_000)
            self.assertGreater(file.stat().st_size,460_000)
            code,out,err=self.run_main(folder,None,runner=fake_runner(OK));self.assertEqual(code,0)
        with tempfile.TemporaryDirectory() as folder:
            file=Path(folder)/'request.json';file.write_text(json.dumps(request(prompt='x'*200_001)))
            code,out,err=self.run_main(folder,None,runner=fake_runner(OK));self.assertEqual(code,1)
    def test_key_never_leaks_from_runner_exceptions(self):
        def runner(*a,**k):raise live.LiveError('boom '+KEY)
        with tempfile.TemporaryDirectory() as folder:
            code,out,err=self.run_main(folder,request(),runner=runner)
            self.assertEqual(code,1);self.assertNotIn(KEY,self.everything(folder,out,err))
    def test_checkpoint_failure_after_a_billed_reply_keeps_the_usage(self):
        with tempfile.TemporaryDirectory() as folder:
            with patch.object(live,'atomic_checkpoint',side_effect=OSError('disk full')):
                code,out,err=self.run_main(folder,request(),runner=fake_runner(OK))
            self.assertEqual(code,1)
            self.assertEqual(json.loads(out),{'error':api.FAILURE,'errorCode':'requestRejected','costUSD':0.0123,'inputTokens':10,'outputTokens':5})
    def test_scrub(self):
        self.assertEqual(api.scrub({'a':[KEY+'x',1,{KEY:KEY}]},KEY),{'a':['[redacted]x',1,{'[redacted]':'[redacted]'}]})
    def test_worker_reads_a_maximal_escaped_request_whole(self):
        # A 200,000-byte prompt of control characters escapes to 1.2M characters; the worker must read all of it.
        value=request(prompt='\u0001'*200_000,system='\u0002'*4000)
        stdin=json.dumps(value)
        self.assertGreater(len(stdin),1_200_000);self.assertLessEqual(len(stdin),api.WORKER_STDIN_CHARS)
        seen=[]
        with patch.dict(os.environ,{api.KEY_VARIABLE:KEY}),patch.object(sys,'argv',['api_turn.py','--worker']),patch.object(sys,'stdin',io.StringIO(stdin)),\
             patch.object(api,'worker_main',side_effect=lambda req,key:seen.append(req) or {'errorCode':'timedOut'}),contextlib.redirect_stdout(io.StringIO()):
            api.main()
        self.assertEqual(seen,[value],'the request arrived whole, not truncated into requestRejected')
    def test_worker_main_cli_scrubs_stdout(self):
        out=io.StringIO()
        body=good();body['choices'][0]['message']['content']='k='+KEY
        opener=Opener(chat=Response(200,body))
        with patch.dict(os.environ,{api.KEY_VARIABLE:KEY}),patch.object(sys,'argv',['api_turn.py','--worker']),patch.object(sys,'stdin',io.StringIO(json.dumps(request()))),\
             patch.object(api,'default_opener',return_value=opener),contextlib.redirect_stdout(out):
            self.assertEqual(api.main(),0)
        self.assertNotIn(KEY,out.getvalue());self.assertIn('k=[redacted]',out.getvalue())

if __name__=='__main__':unittest.main()
