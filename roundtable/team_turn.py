#!/usr/bin/env python3
"""One explicitly selected subscription turn. No API keys or provider fallback."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import pwd
import re
import subprocess
import sys
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))  # needed under python -I (app launches it isolated)
import live_service as live

class TurnFailure(live.LiveError):
    def __init__(self, code, diagnostic=None, resets_at=None):
        self.code=code
        self.diagnostic=diagnostic
        self.resets_at=resets_at
        super().__init__('Selected subscription turn failed')

def claude_result(raw):
    """Only protocol enums/counts; never copy result/errors/account text."""
    try: data=json.loads(raw.get('stdout',''))
    except (ValueError,TypeError): return None
    subtypes=('success','error_during_execution','error_max_turns','error_max_budget_usd','error_max_structured_output_retries')
    if not isinstance(data,dict) or data.get('type')!='result' or data.get('subtype') not in subtypes or type(data.get('is_error')) is not bool:
        return None
    def bounded(value,maximum):return value if type(value) is int and 0<=value<=maximum else None
    status=data.get('api_error_status')
    if type(status) is not int or status not in (400,401,402,403,404,408,409,413,422,429,500,502,503,504,529):status=None
    stop=data.get('stop_reason');terminal=data.get('terminal_reason')
    errors=data.get('errors');denials=data.get('permission_denials')
    return dict(kind='claudeResult',subtype=data['subtype'],isError=data['is_error'],apiErrorStatus=status,
                numTurns=bounded(data.get('num_turns'),1000),
                stopReason=stop if stop in ('end_turn','max_tokens','refusal','tool_deferred_unavailable') else None,
                terminalReason=terminal if terminal in ('completed','max_turns','api_error','aborted_streaming','aborted_tools') else None,
                errorCount=len(errors) if isinstance(errors,list) and len(errors)<=1000 else None,
                permissionDenied=bool(denials) if isinstance(denials,list) and len(denials)<=1000 else None)

def diagnostic(raw, phase, provider=None):
    """Allowlisted process facts only; no stderr, account text or generated prose."""
    state=raw.get('state')
    exit_code=raw.get('exitCode')
    value=dict(version=1, phase=phase,
                state=state if state in ('succeeded','failed','timedOut','outputLimit') else 'unreported',
                exitCode=exit_code if type(exit_code) is int and -255<=exit_code<=255 else None,
                stdoutPresent=bool(raw.get('stdout')), stderrPresent=bool(raw.get('stderr')))
    if phase=='reply' and provider=='claude':
        result=claude_result(raw)
        if result is not None:value['providerResult']=result
    return value

USAGE_LIMIT=re.compile('^You[\u2019\']ve hit your usage limit')

def codex_service_code(raw):
    """Version 2 codex only: a CLI/service event (turn.failed or error), never an item.completed agent message,
    that reports a usage or rate limit. Returns an enum or None; the message text is never copied out."""
    rate=False
    for line in str(raw.get('stdout','')).splitlines():
        try:event=json.loads(line)
        except ValueError:continue
        if not isinstance(event,dict):continue
        kind=event.get('type')
        if kind=='turn.failed':
            detail=event.get('error');text=detail.get('message') if isinstance(detail,dict) else None
        elif kind=='error':text=event.get('message')
        else:continue
        if not isinstance(text,str):continue
        if USAGE_LIMIT.match(text):return 'quotaOrBilling'
        if 'rate limit' in text.lower():rate=True
    return 'rateLimited' if rate else None

RESET_AT=re.compile(r'try again at (Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) ([0-9]{1,2})(?:st|nd|rd|th)?, ([0-9]{4}) ([0-9]{1,2}):([0-9]{2}) ?([AP]M)')
MONTHS='Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split()
# The same-day form the Codex CLI also prints: "try again at 5:05 PM" (today, or tomorrow if that time has passed).
RESET_TIME=re.compile(r'try again at ([0-9]{1,2}):([0-9]{2}) ?([AP]M)(?![^.]*[0-9]{4})')

def codex_reset_at(raw, now=None):
    """When a Codex usage-limit service event names a reset time, that time as ISO 8601 with the local offset.
    Only the parsed timestamp leaves this function, never the message; agent messages are never read."""
    import datetime
    for line in str(raw.get('stdout','')).splitlines():
        try:event=json.loads(line)
        except ValueError:continue
        if not isinstance(event,dict):continue
        kind=event.get('type')
        if kind=='turn.failed':
            detail=event.get('error');text=detail.get('message') if isinstance(detail,dict) else None
        elif kind=='error':text=event.get('message')
        else:continue
        if not isinstance(text,str) or not USAGE_LIMIT.match(text):continue
        found=RESET_AT.search(text)
        if found:
            month,day,year,hour,minute,half=found.groups()
            hour=int(hour)%12+(12 if half=='PM' else 0)
            try:when=datetime.datetime(int(year),MONTHS.index(month)+1,int(day),hour,int(minute)).astimezone()
            except ValueError:continue
        else:
            found=RESET_TIME.search(text)
            if not found:continue
            hour,minute,half=found.groups()
            hour=int(hour)%12+(12 if half=='PM' else 0)
            current=(now or datetime.datetime.now()).astimezone()
            try:when=current.replace(hour=hour,minute=int(minute),second=0,microsecond=0)
            except ValueError:continue
            if when<=current:when=when+datetime.timedelta(days=1)
        if not 2020<=when.year<=2100:continue
        return when.isoformat(timespec='seconds')
    return None

def failure_code(raw, error, provider=None, version=1):
    """Classify in memory; never export provider/account diagnostics or text."""
    message=str(error).lower()
    if raw.get('state') == 'timedOut': return 'timedOut'
    if raw.get('state') == 'outputLimit': return 'outputLimit'
    if version==2 and provider=='codex':
        limit=codex_service_code(raw)
        if limit is not None:return limit
    if 'different model' in message:return 'modelMismatch'
    if 'tool' in message or 'boundary' in message:return 'toolBoundary'
    if 'configuration' in message:return 'configurationRejected'
    result=claude_result(raw) if provider=='claude' else None
    if result is not None and (result['isError'] or result['subtype']!='success'):
        # A refusal can carry terminal_reason=api_error. Do not mislabel it as
        # account access/billing based on a lower-priority status field.
        if result['stopReason']=='refusal':return 'providerRefusal'
        if result['permissionDenied'] or result['stopReason']=='tool_deferred_unavailable':return 'toolBoundary'
        if result['terminalReason']=='api_error':
            if result['apiErrorStatus'] in (401,403):return 'accessRejected'
            if result['apiErrorStatus'] in (402,429):return 'quotaOrBilling'
        if result['subtype']=='error_max_turns':return 'turnLimit'
        if result['subtype']=='error_max_budget_usd':return 'providerBudget'
        if result['subtype']=='error_max_structured_output_retries':return 'invalidReply'
    # Only a failed, empty-stdout invocation with a canonical CLI option error.
    # An arbitrary mention in generated prose or a successful reply is not proof.
    if (raw.get('state') == 'failed' and not raw.get('stdout','').strip()
            and any(re.fullmatch(r"(?:error: )?(?:unknown|unrecognized|unsupported) option ['\"]?--[A-Za-z0-9_-]+['\"]?", line.strip(), re.I)
                    for line in raw.get('stderr','').splitlines())):
        return 'configurationRejected'
    # Reply text is untrusted. Only explicit machine-readable provider error
    # codes may select an account/model category; never search generated prose.
    try:
        data=json.loads(raw.get('stdout',''))
        error_data=data.get('error') if isinstance(data,dict) else None
        code=(error_data.get('code') or error_data.get('type')) if isinstance(error_data,dict) else None
        rejected=isinstance(data,dict) and (data.get('is_error') is True or raw.get('state') != 'succeeded')
        if rejected and code in ('rate_limit_error','usage_limit','insufficient_quota','credit_balance_too_low'): return 'quotaOrBilling'
        if rejected and code in ('model_not_found','invalid_model','model_not_available'): return 'modelUnavailable'
        if rejected and code in ('authentication_error','permission_error'): return 'accessRejected'
    except (ValueError,TypeError): pass
    if raw.get('state') != 'succeeded':return 'providerRejected'
    return 'invalidReply'

def split_usage(provider,raw):
    """(input, output) token counts when the provider reports them separately; None otherwise."""
    try:
        if provider=='claude':
            usage=json.loads(raw['stdout']).get('usage',{})
            inputs=live.count_tokens(usage,['input_tokens','cache_creation_input_tokens','cache_read_input_tokens'])
            outputs=live.count_tokens(usage,['output_tokens'])
        else:
            usage=None
            for line in raw['stdout'].splitlines():
                event=json.loads(line)
                if event.get('type')=='turn.completed':usage=event.get('usage',{})
            if usage is None:return None
            inputs=live.count_tokens(usage,['input_tokens']);outputs=live.count_tokens(usage,['output_tokens'])
    except (ValueError,KeyError,TypeError,AttributeError):return None
    return (inputs,outputs) if inputs is not None and outputs is not None else None

# Version 2 prompts may reach 200,000 bytes (folder code context, large-window seats only; the app enforces which runs).
REQUEST_FILE_LIMITS={1:120_000,2:480_000}
V2_PROMPT_LIMIT=200_000

def execute(request, folder, runner=live.bounded_process, clock=live.continuous_seconds):
    provider=request.get('provider'); model=request.get('model'); binary=request.get('executable')
    version=request.get('version')
    if type(version) is not int or version not in (1,2) or provider not in ('claude','codex'): raise live.LiveError('Invalid team provider')
    # Version 1 keeps its original bounds exactly; version 2 widens them and may set the effort.
    prompt_limit,timeout_limit,reply_limit,effort=(60_000,60,4000,None) if version==1 else (V2_PROMPT_LIMIT,600,request.get('maxReplyBytes',4000),request.get('effort'))
    if version==2:
        if effort is not None and effort not in ('low','medium','high'): raise live.LiveError('Invalid effort')
        if type(reply_limit) is not int or not 1<=reply_limit<=40_000: raise live.LiveError('Invalid reply bound')
        # request.get('jsonSchema') is deliberately ignored: the schema stays in the prompt.
    if not isinstance(model,str) or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._:-]{0,127}',model): raise live.LiveError('Invalid explicit model')
    if not (model.startswith('gpt-') if provider=='codex' else model.startswith(('claude-opus-','claude-sonnet-','claude-haiku-')+(('claude-fable-',) if version==2 else ()))): raise live.LiveError('Unsupported subscription model family')
    if not isinstance(binary,str) or not Path(binary).is_absolute() or not Path(binary).is_file() or not os.access(binary,os.X_OK): raise live.LiveError('Missing selected CLI')
    prompt=request.get('prompt'); timeout=request.get('timeout')
    if not isinstance(prompt,str) or not prompt.strip() or len(prompt.encode())>prompt_limit: raise live.LiveError('Invalid team prompt')
    if type(timeout) is not int or not 1<=timeout<=timeout_limit: raise live.LiveError('Invalid turn timeout')
    deadline=live.request_deadline(request, timeout)
    def remaining(cap):
        value=min(cap,deadline-clock())
        if value<=0: raise TurnFailure('timedOut')
        return value
    home=Path(pwd.getpwuid(os.getuid()).pw_dir).resolve();env=live.clean_environment()
    if Path(env.get('HOME',str(home))).resolve()!=home: raise live.LiveError('Custom HOME is unsupported')
    empty=folder/'empty';empty.mkdir(mode=0o700)
    runtime=folder/'provider-runtime';runtime.mkdir(mode=0o700)
    auth,command=live.commands(provider,binary,runtime,live.sandbox_profile(home))
    # Full model names, per child process only; never /model or global configuration.
    if effort is not None:
        if provider=='claude':
            at=command.index('--effort');command=command[:at+1]+[effort]+command[at+2:]
        else:command=command[:-1]+['-c','model_reasoning_effort='+json.dumps(effort),command[-1]]
    command=command+['--model',model] if provider=='claude' else command[:-1]+['--model',model,command[-1]]
    def invoke(command,prompt,cap):
        limit=remaining(cap)
        return runner(command,prompt,empty,env,limit,deadline=deadline) if runner is live.bounded_process else runner(command,prompt,empty,env,limit)
    auth_raw=invoke(auth,'',min(15,timeout))
    try: live.check_auth(provider,auth_raw)
    except (live.LiveError,ValueError,KeyError,TypeError,AttributeError):
        # A probe that timed out says nothing about the sign-in: report a timeout (try again), not "not signed in".
        if auth_raw.get('state')=='timedOut': raise TurnFailure('timedOut',diagnostic(auth_raw,'authentication',provider)) from None
        raise TurnFailure('authenticationRejected',diagnostic(auth_raw,'authentication',provider)) from None
    raw=invoke(command,prompt,timeout)
    try: parsed=live.parse_reply(provider,raw)
    except (live.LiveError,ValueError,KeyError,TypeError,AttributeError) as error:
        code=failure_code(raw,error,provider,version)
        reset=codex_reset_at(raw) if version==2 and provider=='codex' and code in ('quotaOrBilling','rateLimited') else None
        raise TurnFailure(code,diagnostic(raw,'reply',provider),reset) from None
    if provider=='claude' and parsed['model'] is not None and not (parsed['model']==model or parsed['model'].startswith(model+'-')):
        raise TurnFailure('modelMismatch',diagnostic(raw,'reply',provider))
    if len(parsed['response'].encode())>reply_limit:
        raise TurnFailure('outputLimit',diagnostic(raw,'reply',provider))
    if any(empty.iterdir()): raise live.LiveError('Provider changed the isolated working directory')
    if version==2:
        split=split_usage(provider,raw)
        if split is not None:parsed['inputTokens'],parsed['outputTokens']=split
    parsed['deadlineExceeded']=bool(raw.get('deadlineExceeded')) or clock()>=deadline
    return parsed

def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--request',type=Path,required=True);parser.add_argument('--approved-sha256',required=True);args=parser.parse_args()
    try:
        file=args.request
        if file.is_symlink() or not file.is_file() or file.stat().st_nlink!=1 or file.stat().st_size>REQUEST_FILE_LIMITS[2]: raise live.LiveError('Invalid reviewed turn file')
        raw=file.read_bytes()
        if hashlib.sha256(raw).hexdigest()!=args.approved_sha256: raise live.LiveError('Reviewed turn digest mismatch')
        # Version peek: version 1 keeps its original 120,000-byte file cap; version 2 allows 260,000.
        peek=json.loads(raw)
        limit=REQUEST_FILE_LIMITS[2] if isinstance(peek,dict) and type(peek.get('version')) is int and peek['version']==2 else REQUEST_FILE_LIMITS[1]
        if len(raw)>limit: raise live.LiveError('Invalid reviewed turn file')
        fd=os.open(file.parent/'consumed',os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
        with os.fdopen(fd,'w') as claim:claim.write(args.approved_sha256)
        value=execute(json.loads(raw),file.parent)
        live.atomic_checkpoint(file.parent/'reply.json',value)
        print(json.dumps({'state':'complete'}));return 0
    except (live.LiveError,OSError,ValueError,KeyError,TypeError,AttributeError,subprocess.SubprocessError) as error:
        # Keep provider/account diagnostics out of persistent planning records.
        code=error.code if isinstance(error,TurnFailure) else 'requestRejected'
        value={'error':'Selected subscription turn failed; no retry, model substitution or API fallback.','errorCode':code}
        if isinstance(error,TurnFailure) and error.diagnostic is not None:value['diagnostic']=error.diagnostic
        if isinstance(error,TurnFailure) and error.resets_at:value['resetsAt']=error.resets_at
        print(json.dumps(value));return 1
if __name__=='__main__':raise SystemExit(main())
