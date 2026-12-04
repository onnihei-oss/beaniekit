"""Extra restriction for one explicitly authorized native trial, not production code."""
QUESTION = 'BeanieKit Roundtable saves sessions and replies, captures decisions, exports Markdown and builds approval-gated teams. What is one small next milestone? Give three steps, one acceptance test and one risk. Planning only; no tools or research.'
MODELS = ('gpt-6.1-sol', 'gpt-6-astra')
EXECUTABLE = '/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex'
SOURCE = '''def authorize_codex_trial(request, folder):
    expected_models = ("gpt-6.1-sol", "gpt-6-astra", "gpt-6-astra", "gpt-6.1-sol")
    question = ''' + repr(QUESTION) + '''
    try:
        run_id, index_text = folder.name.rsplit("-", 1)
        import uuid
        uuid.UUID(run_id)
        index = int(index_text)
        if str(index) != index_text or not 0 <= index < 4: raise ValueError()
    except (ValueError, AttributeError): raise live.LiveError("Outside approved four-turn trial")
    if folder.parent.name != "team-turns" or folder.parent.parent.name != "roundtable": raise live.LiveError("Outside trial runtime")
    if request.get("provider") != "codex" or request.get("model") != expected_models[index] or request.get("executable") != ''' + repr(EXECUTABLE) + ''': raise live.LiveError("Outside approved Codex models/path")
    if request.get("timeout") != 45 or question not in request.get("prompt", ""): raise live.LiveError("Outside approved question/time limit")
    claim = folder.parent.parent / "approved-codex-trial-run"
    try:
        fd = os.open(claim, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "w") as file: file.write(run_id)
    except FileExistsError:
        if claim.is_symlink() or not claim.is_file() or claim.stat().st_nlink != 1 or claim.stat().st_size > 64 or claim.read_text() != run_id: raise live.LiveError("Only one approved trial run")
'''
