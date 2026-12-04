"""Extra cloud restriction for a single explicitly approved mixed native trial."""
from codex_trial_scope import QUESTION, EXECUTABLE

def source(claude_executable):
    return '''def authorize_mixed_trial(request, folder):
    choices = {0: ("codex", "gpt-6.1-sol", ''' + repr(EXECUTABLE) + '''), 1: ("claude", "claude-opus-5-5", ''' + repr(claude_executable) + '''), 4: ("codex", "gpt-6.1-sol", ''' + repr(EXECUTABLE) + ''')}
    question = ''' + repr(QUESTION) + '''
    try:
        run_id, index_text = folder.name.rsplit("-", 1)
        import uuid
        uuid.UUID(run_id)
        index = int(index_text)
        if str(index) != index_text or index not in choices: raise ValueError()
    except (ValueError, AttributeError): raise live.LiveError("Outside mixed trial cloud turns")
    if folder.parent.name != "team-turns" or folder.parent.parent.name != "roundtable": raise live.LiveError("Outside mixed trial runtime")
    if (request.get("provider"), request.get("model"), request.get("executable")) != choices[index]: raise live.LiveError("Outside approved mixed models/path")
    if request.get("timeout") != 45 or question not in request.get("prompt", ""): raise live.LiveError("Outside approved question/time limit")
    claim = folder.parent.parent / "approved-mixed-trial-run"
    try:
        fd = os.open(claim, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "w") as file: file.write(run_id)
    except FileExistsError:
        if claim.is_symlink() or not claim.is_file() or claim.stat().st_nlink != 1 or claim.stat().st_size > 64 or claim.read_text() != run_id: raise live.LiveError("Only one approved mixed trial run")
'''
