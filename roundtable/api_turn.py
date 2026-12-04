#!/usr/bin/env python3
"""One explicitly selected OpenRouter turn. Key only via environment; no retry, substitution or fallback."""
import argparse
import datetime
import email.utils
import hashlib
import json
import math
import os
from pathlib import Path
import pwd
import re
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request
import uuid
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))  # needed under python -I (worker)
import live_service as live

KEY_VARIABLE='BEANIEKIT_OPENROUTER_KEY'
BASE='https://openrouter.ai/api/v1'
MODEL_PATTERN=r'(?!openrouter/)[a-z0-9][a-z0-9._-]*/[a-z0-9][a-z0-9._-]*(:batch)?'
MAX_BODY=2_000_000
CODES=('authenticationRejected','quotaOrBilling','rateLimited','accessRejected','modelUnavailable','timedOut',
       'invalidReply','usageUnknown','providerRejected','outputLimit','modelMismatch','requestRejected')
# The app allows 200,000 only for runs with folder code context and 200k-token seats; 120,000 otherwise.
MAX_PROMPT_BYTES=200_000
# The parent hands the worker json.dumps(request) on stdin (ASCII-escaped). One prompt byte can become up to six
# characters (a control character as \u0001; a 4-byte emoji is 12 characters for 4 bytes), so the worker's read bound is
# derived from the request limits instead of a fixed size: a valid request is never cut short.
WORKER_STDIN_CHARS=6*(MAX_PROMPT_BYTES+4000)+20_000
REQUEST_FILE_LIMIT=480_000  # matches team_turn v2: a 200,000-byte prompt with every character JSON-escaped, plus fields
FAILURE='Selected OpenRouter turn failed; no retry, model substitution or fallback.'

class TurnFailure(live.LiveError):
    def __init__(self, code, retry_after=None, billing=None):
        self.code=code; self.retry_after=retry_after; self.billing=billing or {}
        super().__init__('Selected OpenRouter turn failed')

def read_key(env=None):
    """Shape-check only; the value is never echoed in any message."""
    key=(os.environ if env is None else env).get(KEY_VARIABLE)
    if not isinstance(key,str) or not key.startswith('sk-or-') or len(key)>200 or not re.fullmatch(r'[\x21-\x7e]+',key):
        raise TurnFailure('authenticationRejected')
    return key

def scrub(value,key):
    """Replace the key anywhere in a JSON-able value."""
    if not key:return value
    if isinstance(value,str):return value.replace(key,'[redacted]')
    if isinstance(value,list):return [scrub(v,key) for v in value]
    if isinstance(value,dict):return {scrub(k,key):scrub(v,key) for k,v in value.items()}
    return value

def validate_request(request):
    if not isinstance(request,dict) or type(request.get('version')) is not int or request['version']!=1 or request.get('provider')!='openrouter':
        raise live.LiveError('Invalid OpenRouter request')
    model=request.get('model')
    if not isinstance(model,str) or len(model)>200 or not re.fullmatch(MODEL_PATTERN,model) or ':free' in model: raise live.LiveError('Invalid explicit model')
    prompt=request.get('prompt')
    if not isinstance(prompt,str) or not 1<=len(prompt.encode())<=MAX_PROMPT_BYTES: raise live.LiveError('Invalid prompt')
    system=request.get('system')
    if system is not None and (not isinstance(system,str) or len(system.encode())>4000): raise live.LiveError('Invalid system text')
    for name,lo,hi in (('timeout',1,600),('maxReplyBytes',1,40_000),('maxOutputTokens',64,16_000)):
        if type(request.get(name)) is not int or not lo<=request[name]<=hi: raise live.LiveError('Invalid bound: '+name)
    if request.get('effort') not in ('low','medium','high'): raise live.LiveError('Invalid effort')
    if type(request.get('zdr')) is not bool: raise live.LiveError('Invalid zdr flag')
    session=request.get('sessionID')
    try:
        if not isinstance(session,str) or str(uuid.UUID(session)).lower()!=session.lower(): raise ValueError
    except ValueError: raise live.LiveError('Invalid session id') from None

def retry_after(value,now=None):
    """Seconds from a Retry-After header (integer or HTTP-date), clamped 0...86400; None if absent/unparseable."""
    if not isinstance(value,str) or not value.strip():return None
    value=value.strip()
    if re.fullmatch(r'[0-9]{1,12}',value):seconds=int(value)
    else:
        try:
            when=email.utils.parsedate_to_datetime(value)
            if when.tzinfo is None:when=when.replace(tzinfo=datetime.timezone.utc)
            seconds=int(math.ceil(when.timestamp()-(time.time() if now is None else now)))
        except (TypeError,ValueError,IndexError,OverflowError):return None
    return max(0,min(86400,seconds))

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs):return None

def default_opener():
    return urllib.request.build_opener(NoRedirect)

def http_call(opener,url,key,timeout,body=None):
    """(status, parsed JSON or None, headers). Provider text never leaves the worker."""
    if not url.startswith('https://openrouter.ai/'): raise live.LiveError('Unexpected endpoint')
    headers={'Authorization':'Bearer '+key,'X-Title':'BeanieKit','Accept':'application/json'}
    data=None
    if body is not None:
        data=json.dumps(body).encode();headers['Content-Type']='application/json'
    req=urllib.request.Request(url,data=data,headers=headers,method='POST' if body is not None else 'GET')
    try:
        with opener.open(req,timeout=timeout) as response:
            status=response.status if hasattr(response,'status') else response.getcode();raw=response.read(MAX_BODY+1);head=response.headers
    except urllib.error.HTTPError as error:
        status=error.code;head=error.headers
        try:raw=error.read(MAX_BODY+1)
        except (OSError,ValueError):raw=b''
    except (socket.timeout,TimeoutError):raise TurnFailure('timedOut') from None
    except urllib.error.URLError as error:
        raise TurnFailure('timedOut' if isinstance(error.reason,(socket.timeout,TimeoutError)) else 'providerRejected') from None
    if len(raw)>MAX_BODY:raise TurnFailure('invalidReply')
    try:parsed=json.loads(raw.decode('utf-8'))
    except (ValueError,UnicodeDecodeError):parsed=None
    return status,parsed,head

def number(value):
    return float(value) if type(value) in (int,float) and math.isfinite(value) else None

def error_code(status,parsed,head):
    if status==429:
        return 'rateLimited',retry_after(head.get('Retry-After') if head is not None else None)
    if status in (402,403):return 'quotaOrBilling',None
    if status==401:return 'accessRejected',None
    message=None
    if isinstance(parsed,dict) and isinstance(parsed.get('error'),dict):message=parsed['error'].get('message')
    if status==404 or (isinstance(message,str) and 'no endpoints' in message.lower()):return 'modelUnavailable',None
    return 'providerRejected',None

def billing_fields(cost=None,inputs=None,outputs=None):
    """Numeric usage a billed-but-rejected reply carried; only known, in-range values are kept."""
    value={}
    cost=number(cost)
    if cost is not None and 0<=cost<=1000:value['costUSD']=cost
    for name,count in (('inputTokens',inputs),('outputTokens',outputs)):
        if type(count) is int and 0<=count<=10**9:value[name]=count
    return value

def usage_billing(usage):
    if not isinstance(usage,dict):return {}
    return billing_fields(usage.get('cost'),usage.get('prompt_tokens'),usage.get('completion_tokens'))

def worker_main(request,key,opener=None):
    """Returns the one result object the worker prints. Never contains provider text."""
    opener=opener or default_opener()
    try:
        validate_request(request)
        timeout=request['timeout']
        try:status,parsed,head=http_call(opener,BASE+'/key',key,timeout)
        except TurnFailure as failure:
            # Network trouble, a timeout or an oversized body says nothing about the key: keep the transport's own code.
            return {'errorCode':failure.code}
        if status!=200:
            # Only a rejected key is a sign-in problem; a rate limit or a server error on the key check is not.
            if status in (401,403):return {'errorCode':'authenticationRejected'}
            code,wait=error_code(status,parsed,head)
            if code=='modelUnavailable':code='providerRejected'  # a missing /key endpoint is not a missing model
            result={'errorCode':code}
            if code=='rateLimited':result['retryAfterSeconds']=wait
            return result
        data=parsed.get('data') if isinstance(parsed,dict) else None
        if not isinstance(data,dict) or data.get('is_free_tier') is not False:
            return {'errorCode':'authenticationRejected'}
        remaining=number(data.get('limit_remaining'));monthly=number(data.get('usage_monthly'))
        messages=([{'role':'system','content':request['system']}] if request.get('system') else [])+[{'role':'user','content':request['prompt']}]
        body={'model':request['model'],'messages':messages,'max_tokens':request['maxOutputTokens'],'reasoning':{'effort':request['effort']},
              'session_id':request['sessionID'],'provider':{'data_collection':'deny','zdr':request['zdr'],'allow_fallbacks':False}}
        status,parsed,head=http_call(opener,BASE+'/chat/completions',key,timeout,body)
        if status!=200:
            code,wait=error_code(status,parsed,head)
            result={'errorCode':code}
            if code=='rateLimited':result['retryAfterSeconds']=wait
            return result
        if not isinstance(parsed,dict):return {'errorCode':'invalidReply'}
        choices=parsed.get('choices')
        first=choices[0] if isinstance(choices,list) and choices and isinstance(choices[0],dict) else None
        message=first.get('message') if first else None
        content=message.get('content') if isinstance(message,dict) else None
        model=parsed.get('model')
        usage=parsed.get('usage')
        billing=usage_billing(usage)
        # A reply cut off by max_tokens is billed but unusable.
        if first is not None and first.get('finish_reason')=='length':return dict(billing,errorCode='outputLimit')
        if not isinstance(content,str) or not content.strip() or not isinstance(model,str) or len(model)>200:return {'errorCode':'invalidReply'}
        cost=number(usage.get('cost')) if isinstance(usage,dict) else None
        if cost is None or cost<0:return dict(billing,errorCode='usageUnknown')
        def count(container,name):
            value=container.get(name) if isinstance(container,dict) else None
            return value if type(value) is int and 0<=value<=10**9 else 0
        inputs=count(usage,'prompt_tokens');outputs=count(usage,'completion_tokens')
        return {'response':content,'model':model,'tokens':inputs+outputs,'inputTokens':inputs,'outputTokens':outputs,
                'reasoningTokens':count(usage.get('completion_tokens_details'),'reasoning_tokens'),
                'cachedTokens':count(usage.get('prompt_tokens_details'),'cached_tokens'),
                'costUSD':cost,'keyLimitRemaining':remaining,'keyUsageMonthly':monthly}
    except TurnFailure as failure:return {'errorCode':failure.code}
    except (live.LiveError,ValueError,KeyError,TypeError,AttributeError,OSError):return {'errorCode':'providerRejected'}

def model_matches(requested,reported):
    base=requested[:-len(':batch')] if requested.endswith(':batch') else requested
    return reported in (requested,base) or reported.startswith((requested+'-',base+'-'))

def execute(request, folder, key, runner=live.bounded_process, clock=live.continuous_seconds):
    validate_request(request)
    deadline=live.request_deadline(request,request['timeout'])
    limit=min(request['timeout'],deadline-clock())
    if limit<=0:raise TurnFailure('timedOut')
    home=Path(pwd.getpwuid(os.getuid()).pw_dir).resolve();env=live.clean_environment()
    if Path(env.get('HOME',str(home))).resolve()!=home:raise live.LiveError('Custom HOME is unsupported')
    env[KEY_VARIABLE]=key
    empty=folder/'empty';empty.mkdir(mode=0o700)
    command=['/usr/bin/sandbox-exec','-p',live.sandbox_profile(home),sys.executable,'-I','-B',os.path.abspath(__file__),'--worker']
    stdin=json.dumps(request)
    raw=runner(command,stdin,empty,env,limit,deadline=deadline) if runner is live.bounded_process else runner(command,stdin,empty,env,limit)
    if raw.get('state')=='timedOut':raise TurnFailure('timedOut')
    if raw.get('state')=='outputLimit':raise TurnFailure('outputLimit')
    try:
        result=json.loads(raw.get('stdout',''))
        if not isinstance(result,dict):raise ValueError
    except (ValueError,TypeError):raise TurnFailure('providerRejected') from None
    if 'errorCode' in result:
        code=result['errorCode'] if result['errorCode'] in CODES else 'providerRejected'
        wait=result.get('retryAfterSeconds')
        raise TurnFailure(code,wait if type(wait) is int and 0<=wait<=86400 else None,
                          billing_fields(result.get('costUSD'),result.get('inputTokens'),result.get('outputTokens')))
    if raw.get('state')!='succeeded':raise TurnFailure('providerRejected')
    try:
        reply=dict(response=result['response'],model=result['model'])
        if not isinstance(reply['response'],str) or not isinstance(reply['model'],str):raise ValueError
        for name in ('tokens','inputTokens','outputTokens','reasoningTokens','cachedTokens'):
            if type(result[name]) is not int or result[name]<0:raise ValueError
            reply[name]=result[name]
        reply['costUSD']=number(result['costUSD'])
        if reply['costUSD'] is None or reply['costUSD']<0:raise ValueError
        for name in ('keyLimitRemaining','keyUsageMonthly'):reply[name]=number(result.get(name))
    except (KeyError,TypeError,ValueError):raise TurnFailure('invalidReply') from None
    paid=billing_fields(reply['costUSD'],reply['inputTokens'],reply['outputTokens'])
    if not model_matches(request['model'],reply['model']):raise TurnFailure('modelMismatch',billing=paid)
    if len(reply['response'].encode())>request['maxReplyBytes']:raise TurnFailure('outputLimit',billing=paid)
    if any(empty.iterdir()):raise live.LiveError('Provider changed the isolated working directory')
    reply['warnings']=[]
    return reply

def main(runner=live.bounded_process):
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--request',type=Path);parser.add_argument('--approved-sha256')
    parser.add_argument('--worker',action='store_true');args=parser.parse_args()
    if args.worker:
        key=os.environ.get(KEY_VARIABLE,'')
        try:result=worker_main(json.loads(sys.stdin.read(WORKER_STDIN_CHARS)),key)
        except (ValueError,OSError):result={'errorCode':'requestRejected'}
        print(json.dumps(scrub(result,key)));return 0
    if args.request is None or args.approved_sha256 is None:parser.error('--request and --approved-sha256 are required')
    key=None
    try:
        file=args.request
        if file.is_symlink() or not file.is_file() or file.stat().st_nlink!=1 or file.stat().st_size>REQUEST_FILE_LIMIT: raise live.LiveError('Invalid reviewed turn file')
        raw=file.read_bytes()
        if hashlib.sha256(raw).hexdigest()!=args.approved_sha256: raise live.LiveError('Reviewed turn digest mismatch')
        # Key shape is checked before the marker or any child; then dropped from this process's own environment.
        key=read_key();os.environ.pop(KEY_VARIABLE,None)
        fd=os.open(file.parent/'consumed',os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
        with os.fdopen(fd,'w') as claim:claim.write(args.approved_sha256)
        value=execute(json.loads(raw),file.parent,key,runner)
        try:live.atomic_checkpoint(file.parent/'reply.json',scrub(value,key))
        except (live.LiveError,OSError,ValueError,TypeError):
            # The reply was already billed; keep its numeric usage on the failure line.
            raise TurnFailure('requestRejected',billing=billing_fields(value.get('costUSD'),value.get('inputTokens'),value.get('outputTokens'))) from None
        print(json.dumps({'state':'complete'}));return 0
    except (live.LiveError,OSError,ValueError,KeyError,TypeError,AttributeError,subprocess.SubprocessError) as error:
        code=error.code if isinstance(error,TurnFailure) else 'requestRejected'
        value={'error':FAILURE,'errorCode':code}
        if isinstance(error,TurnFailure) and code=='rateLimited':value['retryAfterSeconds']=error.retry_after
        if isinstance(error,TurnFailure):value.update(error.billing)
        print(json.dumps(scrub(value,key)));return 1
if __name__=='__main__':raise SystemExit(main())
