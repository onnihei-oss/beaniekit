# Fixed source-preview development fixtures

These are developer tests of the trusted native viewport and experimental runtime boundary. **They are not connected to the app's Run control.** Standalone source jobs still review and compile source candidates without executing them. The existing trusted appearance-preview route is unchanged. No fixture reads owner code or provider accounts, accepts a candidate file, calls a model, or changes settings. All negative targets, fake settings, helper applications, socket listeners and logs belong to fresh disposable system temporary folders. No default handlers/schemes are registered explicitly. Safari and unrelated applications are untouched.

Run from the repository with installed Xcode (no global developer-directory change):

```text
python3 -B -m unittest discover -s tests/SourceRuntimeFixture -p test_fixture_monitor.py -v
python3 -B tests/SourceRuntimeFixture/run_fixture_tests.py all
python3 -B tests/SourceRuntimeFixture/run_fixture_tests.py native-positive
```

`native-positive` builds and runs only a fixed counter with the current trusted `creative/SourcePreviewMain.swift` harness. Its intentionally allow-default policy is a positive control for Xcode input/resize/close and the viewport regression. It is never used for generated/model source and is not containment evidence. Xcode attaches by the known exact app URL/PID; it never launches, activates or repackages the managed candidate. The small Xcode host is build-only and copies no production app or repository workspace. Export only explicit fixture-window screenshots; automatic Xcode failure diagnostics may contain unrelated OS context and must remain private.

The separate `native-restricted` command uses the same fixed counter under the restrictive profile. It has **not passed**: the installed OS/Xcode reports disabled accessibility or snapshot timeouts. It exits with failure and never switches to the permissive positive control. It is deliberately excluded from `all`; it is an open development acceptance test, not a hidden passing test.

`all` runs the fixed restrictive cases: actual pre-main denial, parent-signature launch constraint, outside read/write/link/relative/fake-settings access, loopback connection and controlled external-app dispatch denials, private write, fork/exec/reexecution/session denial, normal/failed early exit, cancellation, native-parent death, two-phase startup faults, accounting failure, sampled resources and deadline cleanup. The stopped-helper positives exercise the exact same explicit target/API forms with real launch receipts before their negative counterparts. No API/default association is changed to obtain a positive control.

The fixed native supervisor has embedded paths/policy and no arbitrary command/profile arguments. Its C-only child creates its session and installs limits/profile before candidate initialization, then waits. The outside monitor checks the native parent's PID/start-time/group record while the child is still trusted bootstrap code, then releases execution through a private pipe. Pipe EOF aborts startup. The parent stays outside the child profile and keeps the leader unreaped until group cleanup. An independent monitor handles native-parent death. The derived app has a kernel parent-CDhash launch constraint; direct launch fails before the initializer. Empty entitlements on that derived fixture are explicit: this is not a second App Sandbox layer and does not re-sign owner builds.

Limits remain bounded development observations, not universal security guarantees: private SBPL and deprecated sandbox APIs are OS-specific; LaunchServices/WindowServer broker allowances are not proof against every mediated operation; resource byte/count/RSS/output limits are sampled and can overshoot; per-process CPU and per-file size are not aggregate quotas; Darwin identity-lookup-to-signal races and simultaneous loss of all monitors are not eliminated. Native runtime approval/storage/Stop/Quit/reopen integration, descendant fault expansion and full accounting/ancestor pinning still require work before any Run feature.
