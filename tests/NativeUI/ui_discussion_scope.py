"""One owner-authorized UI/Butler discussion, no default live-test route."""
from codex_trial_scope import EXECUTABLE
QUESTION = "Improve the BeanieKit UI and Butler. Style MUST remain retro/pixel: retro PC logo/dashboard, menu/title hierarchy, matching animated hand/arm, useful AI workflows. Existing sessions, replies, decisions and export work. Suggest one concrete change and acceptance test. Keep every reply under 45 words. Critique peers. Planning only; no tools/research, paid APIs, global changes or persistent approvals."
MODELS = ('claude-opus-5-5','qwen2.5:3b','gpt-6.1-sol','claude-opus-5-5','qwen2.5:3b','gpt-6.1-sol','claude-opus-5-5','gpt-6.1-sol')

def source(claude):
    slots={i:('codex' if i in [2,5,7] else 'claude',MODELS[i],EXECUTABLE if i in [2,5,7] else claude) for i in [0,2,3,5,6,7]}
    return '''def authorize_ui_discussion(request, folder):
    import uuid
    choices = '''+repr(slots)+'''
    question = '''+repr(QUESTION)+'''
    try:
        run_id, index_text = folder.name.rsplit("-",1)
        uuid.UUID(run_id)
        index = int(index_text)
        if str(index) != index_text or index not in choices: raise ValueError()
    except (ValueError,AttributeError): raise live.LiveError("Outside authorized UI discussion slots")
    if folder.parent.name != "team-turns" or folder.parent.parent.name != "roundtable": raise live.LiveError("Outside UI discussion runtime")
    if (request.get("provider"),request.get("model"),request.get("executable")) != choices[index]: raise live.LiveError("Outside authorized models/path")
    if request.get("timeout") != 45 or question not in request.get("prompt",""): raise live.LiveError("Outside authorized question/time")
    claim = folder.parent.parent / "authorized-ui-discussion-run"
    try:
        fd=os.open(claim,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600)
        with os.fdopen(fd,"w") as file:file.write(run_id)
    except FileExistsError:
        if claim.is_symlink() or not claim.is_file() or claim.stat().st_nlink != 1 or claim.stat().st_size > 64 or claim.read_text() != run_id: raise live.LiveError("Only one authorized UI discussion run")
'''
