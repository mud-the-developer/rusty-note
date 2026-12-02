param([string]$Binary='target/release/rusty-note.exe')
# Windows PowerShell 5.1 or pwsh. Keep this script ASCII; decode the fixture explicitly.
. (Join-Path $PSScriptRoot 'validate-inline-sticker.ps1') -Binary $Binary -HelpersOnly
$out = Join-Path $root ('target/korean-edit-smoke/'+[Guid]::NewGuid().ToString('N'))
$fixture = Join-Path $root 'tests/fixtures/korean-edit.md'
$fixtureHash = (Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash
$utf8 = [Text.UTF8Encoding]::new($false,$true)

# Only WM_USER-and-below messages with documented system marshalling carry pointers.
# Never send a foreign-process pointer in EM_EXGETSEL, TOM, or an IMM request.
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class KoreanEditProbe {
    [DllImport("user32.dll")] public static extern bool UpdateWindow(IntPtr h);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder name, int n);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, EntryPoint="SendMessageTimeoutW", ExactSpelling=true)]
    static extern IntPtr ReadText(IntPtr h, uint m, IntPtr w, [Out] StringBuilder l, uint flags, uint timeout, out UIntPtr result);
    [DllImport("user32.dll", CharSet=CharSet.Unicode, EntryPoint="SendMessageTimeoutW", ExactSpelling=true)]
    static extern IntPtr WriteText(IntPtr h, uint m, IntPtr w, string l, uint flags, uint timeout, out UIntPtr result);
    public static void CheckOwner(IntPtr h, int expectedPid, string expectedClass) {
        uint pid; var name = new StringBuilder(100);
        if (h == IntPtr.Zero || GetWindowThreadProcessId(h, out pid) == 0 || pid != (uint)expectedPid ||
            GetClassNameW(h,name,name.Capacity) == 0 || !String.Equals(name.ToString(),expectedClass,StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Expected owned " + expectedClass + " HWND");
    }
    public static string Text(IntPtr h) {
        // Far larger than this fixed fixture; a full buffer is a test failure, not truncation.
        var b = new StringBuilder(4096); UIntPtr n;
        if (ReadText(h,0x000d,(IntPtr)b.Capacity,b,2,5000,out n) == IntPtr.Zero || n.ToUInt64() >= (ulong)b.Capacity-1)
            throw new InvalidOperationException("WM_GETTEXT failed or exceeded the fixture bound");
        return b.ToString();
    }
    public static void Replace(IntPtr h, string text) {
        UIntPtr ignored;
        if (WriteText(h,0x00c2,(IntPtr)1,text,2,5000,out ignored) == IntPtr.Zero)
            throw new InvalidOperationException("EM_REPLACESEL timed out");
    }
}
'@
function Child([int]$id) {
    $h = [InlineStickerProbe]::GetDlgItem($script:hwnd,$id)
    $class = if ($id -eq 101) {'RICHEDIT50W'} else {'Edit'}
    [KoreanEditProbe]::CheckOwner($h,$script:p.Id,$class)
    return $h
}
function EqualText([string]$actual,[string]$expected,[string]$label) {
    # PowerShell -ceq is linguistic; canonically equivalent strings need not have the same bytes.
    if (![string]::Equals($actual,$expected,[StringComparison]::Ordinal)) {throw "$label : exact text differs"}
}
function ExactFile([string]$path,[string]$expected) {
    # Strict whole-file UTF-8 decode: BOM remains U+FEFF; a byte difference cannot hide behind normalization.
    EqualText ($utf8.GetString([IO.File]::ReadAllBytes($path))) $expected $path
}
function NoSaveYet {
    ExactFile $original $before
    if ([IO.File]::Exists($original+'.bak')) {throw 'Backup created before explicit committed Save'}
}
function Selection([IntPtr]$h,[int]$a,[int]$b) {
    $r = [UIntPtr]::Zero
    if ([InlineStickerProbe]::SendMessageTimeoutW($h,0x00b0,[IntPtr]::Zero,[IntPtr]::Zero,2,5000,[ref]$r) -eq [IntPtr]::Zero) {throw 'EM_GETSEL failed'}
    # All fixture controls are shorter than 64 Ki UTF-16 units (packed EM_GETSEL result).
    $packed = $r.ToUInt64()
    if (($packed -band 65535) -ne $a -or (($packed -shr 16) -band 65535) -ne $b) {throw "Native selection differs from $a..$b (packed $packed)"}
}
function SelectUnits([IntPtr]$h,[int]$a,[int]$b) {
    Send $h 0x00b1 $a $b # EM_SETSEL, UTF-16 units, no remote pointer
    Selection $h $a $b
}
function Command([int]$id) {Message 0x0111 $id}
function PostOwned([IntPtr]$h,[uint32]$msg,[int]$w=0) {
    if (![InlineStickerProbe]::PostMessageW($h,$msg,[IntPtr]$w,[IntPtr]::Zero)) {throw "Posting owned message $msg failed"}
}
function QueueBarrier([string]$label,[int]$postCommand=0,[switch]$AllowWarning) {
    # A sent query can overtake an END/ESC notification posted by the subclass. Queue a fresh
    # metrics request behind it, then fence the file write with WM_NULL on the same UI thread.
    [IO.File]::Delete($script:metrics)
    if ($postCommand) {PostOwned $script:hwnd 0x0111 $postCommand}
    PostOwned $script:hwnd 0x8001
    $clock = [Diagnostics.Stopwatch]::StartNew(); $dismissed = $false
    while (![IO.File]::Exists($script:metrics)) {
        if ($script:p.HasExited -or $clock.ElapsedMilliseconds -gt 5000) {throw "UI queue did not reach $label"}
        $dlg = [InlineStickerProbe]::Find($script:p.Id,'#32770')
        if ($dlg -ne [IntPtr]::Zero -and [InlineStickerProbe]::IsWindowVisible($dlg)) {
            if (!$AllowWarning -or [InlineStickerProbe]::GetDlgItem($dlg,1) -eq [IntPtr]::Zero -or [InlineStickerProbe]::GetDlgItem($dlg,6) -ne [IntPtr]::Zero) {throw "Unexpected owned modal decision at $label"}
            if (!$dismissed) {PostOwned $dlg 0x0111 1; $dismissed = $true}
        } elseif ($dismissed) {
            # A modal loop may already have dispatched our first probe while its owner was borrowed.
            PostOwned $script:hwnd 0x8001; $dismissed = $false
        }
        Start-Sleep -Milliseconds 15
    }
    Message 0
}
function AltArrow([IntPtr]$child,[int]$key) {
    # Posted rather than sent: the real accelerator dispatcher reads WM_SYSKEYDOWN's Alt bit.
    if (![InlineStickerProbe]::PostMessageW($child,0x0104,[IntPtr]$key,[IntPtr]0x20000001)) {throw 'Could not post owned Alt+arrow'}
    QueueBarrier 'owned Alt+arrow'
}
function CheckToolbar($m,[string]$label) {
    $b = [Drawing.Bitmap]::new((Join-Path $case ($label+'-parent.png')))
    try {
        # Check just the glyph interiors, not button edges or pixels from a child window.
        foreach ($cx in @(27,63,101,($m.width_dip-99),($m.width_dip-63),($m.width_dip-27))) {
            $low=1.0; $high=0.0
            for ($y=[int](15*$m.scale); $y -le [int](33*$m.scale); $y++) {
                for ($x=[int](($cx-9)*$m.scale); $x -le [int](($cx+9)*$m.scale); $x++) {
                    $v=$b.GetPixel($x,$y).GetBrightness()
                    $low=[math]::Min($low,$v); $high=[math]::Max($high,$v)
                }
            }
            if ($high-$low -lt 0.28) {throw "Missing or low-contrast toolbar glyph at $cx DIP in $label"}
        }
    } finally {$b.Dispose()}
}
function WorkingAt($m,[string]$expected,[string]$label) {
    if (!$m.inline.directory) {throw "Missing isolated draft: $label"}
    $directory = $m.inline.directory -replace '^\\\\\?\\UNC\\','\\' -replace '^\\\\\?\\',''
    $draftRoot = [IO.Path]::GetFullPath((Join-Path $case 'inline-drafts'))
    if (![string]::Equals([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($directory)),$draftRoot,[StringComparison]::OrdinalIgnoreCase)) {throw 'Draft is outside the isolated case'}
    EqualText (Working $m) $expected $label
}
function Checkpoint([string]$label,[string]$expected) {
    Message 0x8021 3 # Flush the active draft through the app, not through the fixture writer.
    $m = Metrics $label
    WorkingAt $m $expected $label
    return $m
}
function ActiveAt($m,[int]$offset,[string]$expected) {
    if (!$m.inline.active -or !$m.inline.focused -or $m.inline.active_source.start -ne $offset) {throw "Wrong active body/caret at byte $offset"}
    $h = Child 101
    EqualText ([KoreanEditProbe]::Text($h)) $expected 'RichEdit text'
    return $h
}
function SourceOffset([string]$fragment) {
    $i = $before.IndexOf($fragment,[StringComparison]::Ordinal)
    if ($i -lt 0) {throw 'Fixture body not found'}
    return $utf8.GetByteCount($before.Substring(0,$i))
}
function Retained([string]$label) {
    $m = Checkpoint $label $before
    if (!$m.inline.composing -or !$m.inline.pending) {throw "Lost pending composition: $label"}
    if ((ActiveAt $m $firstOffset $preeditText) -ne $firstChild) {throw "Replaced composing HWND: $label"}
    Selection $firstChild $mark ($mark+$interim.Length)
    $inputPath = [IO.Path]::Combine($m.inline.directory,'inline-input.json')
    $savedInput = ([IO.File]::ReadAllText($inputPath) | ConvertFrom-Json).paragraph
    EqualText (-join [char[]]$savedInput.utf16) $preeditText "$label retained UTF-16"
    if ($savedInput.selection.start -ne $mark -or $savedInput.selection.end -ne $mark+$interim.Length) {throw "Lost checkpoint selection: $label"}
    NoSaveYet
}
function ResizeOwned([int]$width,[int]$height,[double]$scale) {
    if (![InlineStickerProbe]::SetWindowPos($script:hwnd,[IntPtr]::Zero,0,0,[int]($width*$scale),[int]($height*$scale),0x16)) {throw 'Could not resize owned HWND without activating it'}
}
function ProfileIdle {
    # Do not count a legitimate pending paint from the just-finished action as idle churn.
    # UpdateWindow only delivers WM_PAINT if the owned HWND currently has an update region.
    QueueBarrier 'idle-start'; $null = [KoreanEditProbe]::UpdateWindow($script:hwnd)
    $quiet = Metrics 'idle-before'; $script:p.Refresh(); $cpu = $script:p.TotalProcessorTime.TotalMilliseconds
    $clock = [Diagnostics.Stopwatch]::StartNew(); Start-Sleep -Milliseconds 1200; $clock.Stop()
    $script:p.Refresh(); $cpuDelta = $script:p.TotalProcessorTime.TotalMilliseconds-$cpu; $idle = Metrics 'idle-after'
    $paints = $idle.paint_count-$quiet.paint_count
    [PSCustomObject]@{interval_ms=$clock.ElapsedMilliseconds;cpu_ms=$cpuDelta;paint_delta=$paints;working_set_bytes=$script:p.WorkingSet64;private_bytes=$script:p.PrivateMemorySize64;checkpoint_timer=$idle.inline.checkpoint_timer;animation=$idle.animation_active} | ConvertTo-Json | Set-Content (Join-Path $case 'idle-profile.json')
    if ($paints -ne 0 -or $idle.inline.checkpoint_timer -or $idle.animation_active) {throw 'Unexpected idle paint, timer, or animation; see profile'}
}

# Derive Unicode expectations from the UTF-8 fixture. Keep its LF form untouched in the repository.
$lf = $utf8.GetString([IO.File]::ReadAllBytes($fixture)).Replace("`r`n","`n")
$blocks = $lf.TrimEnd([char]10) -split "`n`n"
if ($blocks.Count -ne 4 -or !$blocks[1].StartsWith('```text') -or !$blocks[0].Contains('__')) {throw 'Unexpected Korean fixture structure'}
$firstMd,$fence,$secondMd,$lastMd = $blocks
$firstText = $firstMd.Replace('_',''); $secondText = $secondMd.Replace('**','')
$target = [regex]::Match($secondMd,'\*\*([^*]+)\*\*').Groups[1].Value
$jamo = -join [char[]]@(0x1112,0x1161,0x11ab); $emoji = [char]::ConvertFromUtf32(0x1f600); $accent = 'e'+[char]0x0301
$interim = [string][char]0x314e; $final = -join [char[]]@(0xc218,0xc815)
if (!$target -or !$secondText.Contains($jamo+' '+$emoji+' '+$accent)) {throw 'Fixture lacks expected mixed Unicode and bold replacement target'}
$before = ([string][char]0xfeff)+$lf.Replace("`n","`r`n")
$expected = $before.Replace(('**'+$target+'**'),('**'+$final+'**'))
$firstOffset = SourceOffset $firstMd; $secondOffset = SourceOffset $secondMd
$lastOffset = SourceOffset $lastMd
$mark = $firstText.IndexOf($jamo,[StringComparison]::Ordinal); if ($mark -lt 0) {throw 'Missing decomposed first-body selection'}
$preeditText = $firstText.Replace($jamo,$interim)
$limitation = 'Owned synthetic WM_IME_START/END plus native EM_REPLACESEL/selection. Ctrl+B/I exercise the native style-command handler, Alt+arrows the message loop, other Ctrl shortcuts WM_COMMAND. Not physical keystrokes, an installed Korean IME/TSF session, candidate UI, or proof the IME consumes Escape. No input-layout changes, clipboard use, or foreground injection.'
New-Item -ItemType Directory -Force $out | Out-Null
Write-Output "Korean edit smoke artifacts: $out"
Write-Output $limitation
[IO.File]::WriteAllText((Join-Path $out 'scope.txt'),$limitation,$utf8)
foreach ($mode in @('inline','source','empty','bold-caret','italic-caret')) {
    $case = Join-Path $out $mode; $notes = Join-Path $case 'notes'; New-Item -ItemType Directory -Force $notes | Out-Null
    $original = Join-Path $notes 'Korean.md'; $other = Join-Path $case 'unused-drop.md'
    $state = Join-Path $case 'state.json'; $script:metrics = Join-Path $case 'live.json'
    $caretCase = $mode -in @('bold-caret','italic-caret')
    $startingSource = if ($mode -eq 'empty') {''} elseif ($caretCase) {
        $marker = if ($mode -eq 'bold-caret') {'**'} else {'*'}
        $ga = [string][char]0xac00; $na = [string][char]0xb098; $da = [string][char]0xb2e4
        $bom = [string][char]0xfeff
        $bom+$marker+$ga+$na+$marker+"`r`n"
    } else {$before}
    [IO.File]::WriteAllText($original,$startingSource,$utf8); [IO.File]::WriteAllText($other,'# Isolated drop target',$utf8)
    [IO.File]::WriteAllText($state,'{"x":100,"y":100,"width":600,"height":680,"pinned":false,"light":false,"sidebar_open":false}',$utf8)
    $theme = 'dark'; $script:viewerModeArgs = @('--notes-dir',('"'+$notes+'"'))
    if ($mode -eq 'source') {$script:viewerModeArgs += '--editor'} # no --inline-edit: exercise the default
    $script:p = $null
    try {
        Launch
        [KoreanEditProbe]::CheckOwner($script:hwnd,$script:p.Id,'RustyNote.Native')
        $initial = Metrics 'initial'
        Command 200 # Ctrl+E command routed by the application
        if ($caretCase) {
            $m = Metrics 'styled-paragraph'; $child = ActiveAt $m 3 ($ga+$na)
            SelectUnits $child 1 1
            $styleCommand = if ($mode -eq 'bold-caret') {2} else {3}
            Message 0x8020 $styleCommand # Same parent message the RichEdit Ctrl+B/I handler posts.
            Send $child 0x010d; [KoreanEditProbe]::Replace($child,$da)
            $m = Checkpoint 'caret-preedit' $startingSource
            if (!$m.inline.composing -or !$m.inline.pending) {throw 'Caret preedit was not retained'}
            Send $child 0x010e; QueueBarrier 'caret composition END'
            $committed = $bom+$marker+$ga+$marker+$da+$marker+$na+$marker+"`r`n"
            $m = Checkpoint 'caret-committed' $committed
            if ($m.inline.pending -or (ActiveAt $m 3 ($ga+$da+$na)) -ne $child) {throw 'Caret commit lost its control or left pending input'}
            ExactFile $original $startingSource
            Command 201; ExactFile $original $committed; ExactFile ($original+'.bak') $startingSource
            Command 203; CloseOwned; Write-Output "$mode : native toggle, preedit, insertion format and exact Save/backup passed."
            continue
        }
        if ($mode -eq 'empty') {
            # The synthetic preedit is not an actual IMM undo group. Require an immediate Undo/Redo
            # of the committed text whether Msftedit supplies a unit or the document supplies it.
            $m = Metrics 'empty-active'; $blank = ActiveAt $m 0 ''; Selection $blank 0 0
            Send $blank 0x010d; [KoreanEditProbe]::Replace($blank,$final)
            $m = Checkpoint 'empty-preedit' ''; ExactFile $original ''
            if (!$m.inline.composing) {throw 'Missing empty-body composition boundary'}
            Send $blank 0x010e; QueueBarrier 'empty END'
            $m = Checkpoint 'native-result' $final
            if ($m.inline.pending) {throw 'Accepted result marked pending'}
            Command 230; $m = Checkpoint 'composition-undo' ''
            if ($m.inline.dirty -or $m.inline.pending) {throw 'Undo did not return to the empty original'}
            Command 231; $m = Checkpoint 'composition-redo' $final
            if (!$m.inline.active) {Command 200; $m = Metrics 'resume-result'}
            $blank = ActiveAt $m 0 $final
            # Ordinary committed Unicode typing must use RichEdit's own undo and redo on the
            # same HWND, preserving the preceding IME result.
            SelectUnits $blank $final.Length $final.Length; TypeText $target
            $m = Checkpoint 'typed-after-ime' ($final+$target)
            if (!$m.inline.native_undo) {throw 'Committed typing did not create a native undo unit'}
            Command 230; $m = Checkpoint 'native-undo' $final
            if ((ActiveAt $m 0 $final) -ne $blank -or !$m.inline.native_redo) {throw 'Native Undo lost caret control or redo'}
            Command 231; $m = Checkpoint 'native-redo' ($final+$target)
            if ((ActiveAt $m 0 ($final+$target)) -ne $blank) {throw 'Native Redo replaced the active control'}
            Command 230; $m = Checkpoint 'native-undo-again' $final
            ExactFile $original ''; Command 201; ExactFile $original $final; ExactFile ($original+'.bak') ''
            Command 203; CloseOwned; Write-Output 'Empty file: committed composition undo/redo, native typing undo/redo on the same HWND, exact Save/backup passed.'
            continue
        }
        if ($mode -eq 'source') {
            $edit = Child 100
            EqualText ([KoreanEditProbe]::Text($edit)) $before 'Full-source edit buffer'
            $at = $before.IndexOf($target,[StringComparison]::Ordinal)
            SelectUnits $edit $at ($at+$target.Length); Send $edit 0x010d
            [KoreanEditProbe]::Replace($edit,$interim); SelectUnits $edit $at ($at+$interim.Length)
            $intermediate = $before.Remove($at,$target.Length).Insert($at,$interim)
            QueueBarrier 'full-source blocked Save' 201 -AllowWarning
            NoSaveYet
            if ((Child 100) -ne $edit) {throw 'Save replaced the full-source EDIT'}
            EqualText ([KoreanEditProbe]::Text($edit)) $intermediate 'Full-source preedit'
            Selection $edit $at ($at+$interim.Length)
            QueueBarrier 'full-source blocked finish' 203 -AllowWarning
            if ((Child 100) -ne $edit) {throw 'Finish detached the composing full-source EDIT'}
            EqualText ([KoreanEditProbe]::Text($edit)) $intermediate 'Full-source blocked finish'; NoSaveYet
            [KoreanEditProbe]::Replace($edit,$final); Send $edit 0x010e; QueueBarrier 'source END'
            EqualText ([KoreanEditProbe]::Text($edit)) $expected 'Full-source final buffer'; NoSaveYet
            Command 201; ExactFile $original $expected; ExactFile ($original+'.bak') $before
            Command 203
            if ([InlineStickerProbe]::GetDlgItem($script:hwnd,100) -ne [IntPtr]::Zero) {throw 'Source editor did not finish after explicit Save'}
            CloseOwned; Write-Output 'Full-source EDIT: preedit Save refused; final Save and original backup match exactly.'
            continue
        }

        if (!$initial.inline.enabled -or $initial.read_only -or $initial.light) {throw 'Expected default editable dark sticker'}
        $m = Metrics 'keyboard-first'; $firstChild = ActiveAt $m $firstOffset $firstText; Selection $firstChild 0 0
        SelectUnits $firstChild $mark ($mark+$jamo.Length); Command 200; Selection $firstChild $mark ($mark+$jamo.Length)
        Send $firstChild 0x010d # WM_IME_STARTCOMPOSITION: subclass must keep the native edit authoritative
        [KoreanEditProbe]::Replace($firstChild,$interim); SelectUnits $firstChild $mark ($mark+$interim.Length)
        Retained 'first-preedit'
        Command 201; Retained 'blocked-save'
        # Check navigation guards before Escape: a real IME is allowed to finish cancellation itself.
        foreach ($id in @(203,220,233,232)) {Command $id; Retained "blocked-command-$id"}
        Send $firstChild 0x0100 27; QueueBarrier 'child Escape'
        $m = Checkpoint 'child-escape' $before; NoSaveYet
        if ((Child 101) -ne $firstChild -or $m.inline.active_source.start -ne $firstOffset) {throw 'Escape exited the composing paragraph'}
        $afterEsc = [KoreanEditProbe]::Text($firstChild)
        if ([string]::Equals($afterEsc,$preeditText,[StringComparison]::Ordinal)) {
            # A synthetic Escape has no real composition string to cancel. Model the IME's
            # restoration before END; do not assume Escape consumed text or kept a selection.
            if (!$m.inline.composing) {Send $firstChild 0x010d}
            SelectUnits $firstChild $mark ($mark+$interim.Length); [KoreanEditProbe]::Replace($firstChild,$jamo)
            Send $firstChild 0x010e
        } else {
            EqualText $afterEsc $firstText 'Native cancellation must be lossless'
            if ($m.inline.composing) {Send $firstChild 0x010e}
        }
        QueueBarrier 'cancel END'
        $m = Checkpoint 'cancelled' $before
        if ($m.inline.composing -or $m.inline.pending -or $m.inline.dirty -or (ActiveAt $m $firstOffset $firstText) -ne $firstChild) {throw 'Cancelled preedit changed noncanonical emphasis or detached RichEdit'}
        NoSaveYet

        Command 232; $m = Metrics 'previous-boundary'; $null = ActiveAt $m $firstOffset $firstText
        AltArrow $firstChild 0x28; $m = Metrics 'down-across-fence'; $nextChild = ActiveAt $m $secondOffset $secondText
        AltArrow $nextChild 0x26; $m = Metrics 'up-across-fence'; $null = ActiveAt $m $firstOffset $firstText
        Command 233; $m = Metrics 'commit-target'; $secondChild = ActiveAt $m $secondOffset $secondText
        $at = $secondText.IndexOf($target,[StringComparison]::Ordinal)
        SelectUnits $secondChild $at ($at+$target.Length); Send $secondChild 0x010d
        [KoreanEditProbe]::Replace($secondChild,$interim); SelectUnits $secondChild $at ($at+$interim.Length)
        $m = Checkpoint 'second-preedit' $before
        if (!$m.inline.composing -or !$m.inline.pending) {throw 'Final replacement was not staged as preedit'}
        # Unlike the first body, this body has real destinations in BOTH directions.
        foreach ($id in @(232,233)) {
            Command $id; $m = Checkpoint "middle-blocked-$id" $before
            if (!$m.inline.composing -or (ActiveAt $m $secondOffset ($secondText.Replace($target,$interim))) -ne $secondChild) {throw "Command $id moved the middle preedit"}
            Selection $secondChild $at ($at+$interim.Length); NoSaveYet
        }
        [KoreanEditProbe]::Replace($secondChild,$final)
        $m = Checkpoint 'result-before-end' $before
        if (!$m.inline.composing) {throw 'Composition ended before its END boundary'}
        Send $secondChild 0x010e; QueueBarrier 'commit END'
        $finalText = $secondText.Replace($target,$final)
        $m = Checkpoint 'committed-once' $expected
        if ($m.inline.composing -or $m.inline.pending -or !$m.inline.dirty -or (ActiveAt $m $secondOffset $finalText) -ne $secondChild) {throw 'Final result not committed to the active body'}
        $bold = @($m.inline.styles | Where-Object {$_.bold -eq -1 -and $_.start -eq $at -and $_.end -eq $at+$final.Length})
        if ($bold.Count -ne 1) {throw 'Native bold does not cover the committed Korean replacement'}
        NoSaveYet
        # No queue barrier, metrics, or checkpoint between START, native replacement and END.
        # Fast full-token commits must not adopt the left space's plain style either.
        foreach ($pair in @(@($target,$before),@($final,$expected))) {
            SelectUnits $secondChild $at ($at+$final.Length)
            Send $secondChild 0x010d; [KoreanEditProbe]::Replace($secondChild,$pair[0]); Send $secondChild 0x010e
            QueueBarrier 'rapid END'; $m = Checkpoint ('rapid-'+$pair[0]) $pair[1]
            if ($m.inline.pending -or !$m.inline.active) {throw 'Rapid result left pending or detached'}
        }

        foreach ($light in @($false,$true)) {
            if ($light) {Message 0x100 0x54} # sticker theme command, not foreground keystrokes
            foreach ($width in @(600,360)) {
                $height = if ($width -eq 600) {680} else {430}
                ResizeOwned $width $height $m.scale; $label = "light-$light-width-$width"
                $m = Metrics $label
                if ($m.light -ne $light -or [math]::Abs($m.width_dip-$width) -gt 32) {throw "Theme/width not applied: $label"}
                $null = ActiveAt $m $secondOffset $finalText; Capture $label; CheckToolbar $m $label
            }
        }
        Command 203 # Ctrl+Enter: stop editing without writing the original
        $m = Checkpoint 'finished-not-saved' $expected
        if ($m.inline.active -or [InlineStickerProbe]::GetDlgItem($script:hwnd,101) -ne [IntPtr]::Zero) {throw 'Ctrl+Enter command left a paragraph editor open'}
        NoSaveYet
        # Native synthetic interim replacements are not IMM undo groups. After leaving the
        # paragraph, one real document Undo must restore the exact original, not the preedit.
        Command 230; $m = Checkpoint 'document-undo' $before
        if ($m.inline.dirty) {throw 'Undo did not restore the clean source'}
        Command 231; $m = Checkpoint 'document-redo' $expected; NoSaveYet
        Command 201; ExactFile $original $expected; ExactFile ($original+'.bak') $before
        $m = Metrics 'saved'; if ($m.inline.dirty) {throw 'Explicit Save left the draft dirty'}

        # At the bottom of the narrow viewer the first body is no longer visible. Use actual
        # rendered body bounds; Ctrl+E must not jump back to the beginning of the document.
        Message 0x0100 0x23; $m = Metrics 'bottom-viewport'
        $visible = @($m.inline.paragraphs | Where-Object {$_.supported -and $_.y+$_.height -gt 106 -and $_.y -lt $m.height_dip-46} | Sort-Object start)
        if (!$visible.Count -or $m.scroll -le 0 -or $visible[0].start -eq $firstOffset) {throw 'Fixture did not establish a scrolled viewport'}
        $offset = $visible[0].start; $visibleText = if ($offset -eq $secondOffset) {$finalText} else {$lastMd}
        Command 200; $m = Metrics 'keyboard-visible'; $h = ActiveAt $m $offset $visibleText; Selection $h 0 0
        if ($offset -eq $secondOffset) {Command 233}
        Command 233; $m = Metrics 'next-boundary'; $null = ActiveAt $m $lastOffset $lastMd
        Command 203; ProfileIdle; CloseOwned
        Write-Output 'Default RichEdit: cancellation, blocked commands, single final edit, navigation, undo/redo, exact Save/backup, themes and idle profile passed.'
    } finally {
        # A failure can leave a composing control or a modal window. Stop only this process;
        # do not answer a dirty-file decision during cleanup or touch an existing user window.
        if ($script:p -and !$script:p.HasExited) {CrashOwned}
    }
}
if ((Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash -ne $fixtureHash) {throw 'Repository fixture changed'}
Write-Output 'Korean edit smoke passed. Physical Korean IME/TSF and candidate UI were not tested.'
