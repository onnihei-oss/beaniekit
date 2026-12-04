"""One exact UI implementation request using an existing Codex subscription. No API fallback."""
SOURCE='''
def authorize_ui_worker_trial(request):
    root=Path(__file__).resolve().parents[1]
    scope=json.loads((root/'ui-worker-trial-scope.json').read_text())
    if (set(request)!={'version','provider','model','executable','timeout','prompt','deadlineNanoseconds','bootSessionID'} or request.get('version')!=1 or request.get('provider')!='codex' or request.get('model')!=scope['model']
        or request.get('executable')!=scope['executable'] or request.get('timeout')!=60
        or not isinstance(request.get('prompt'),str) or hashlib.sha256(request['prompt'].encode()).hexdigest()!=scope['promptSHA256']):
        raise live.LiveError('Outside the owner-authorized one-call UI worker trial')
    live.request_deadline(request,60)
    fd=os.open(root/'ui-worker-trial-consumed',os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
    with os.fdopen(fd,'w') as file:file.write(scope['promptSHA256'])
'''
