param([string]$Binary='target/release/rusty-note.exe')
# No foreground keys, clipboard, IME/profile changes, or user note/state paths.
. (Join-Path $PSScriptRoot 'validate-inline-sticker.ps1') -Binary $Binary -HelpersOnly
$out=Join-Path $root ('target/quick-open-smoke/'+[Guid]::NewGuid().ToString('N'))
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class PickerProbe {
 [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h,uint cmd);
 [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
 [DllImport("user32.dll")] static extern bool IsChild(IntPtr h,IntPtr child);
 [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr h);
 [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint thread,ref GUI info);
 [DllImport("user32.dll",EntryPoint="SendMessageTimeoutW")] static extern IntPtr Query(IntPtr h,uint msg,IntPtr w,IntPtr l,uint flags,uint timeout,out UIntPtr result);
 [StructLayout(LayoutKind.Sequential)] struct GUI {public int size,flags;public IntPtr active,focus,capture,menu,move,caret;public int l,t,r,b;}
 [DllImport("user32.dll",EntryPoint="SendMessageTimeoutW",CharSet=CharSet.Unicode)] static extern IntPtr Write(IntPtr h,uint msg,IntPtr w,string l,uint flags,uint timeout,out UIntPtr result);
 [DllImport("user32.dll",EntryPoint="SendMessageTimeoutW",CharSet=CharSet.Unicode)] static extern IntPtr Read(IntPtr h,uint msg,IntPtr w,[Out] StringBuilder l,uint flags,uint timeout,out UIntPtr result);
 public static bool Owned(IntPtr h,int pid,IntPtr owner){uint p;return h!=IntPtr.Zero && GetWindowThreadProcessId(h,out p)!=0 && p==pid && GetWindow(h,4)==owner;}
 public static bool Child(IntPtr h,int pid,IntPtr parent){uint p;return h!=IntPtr.Zero && GetWindowThreadProcessId(h,out p)!=0 && p==pid && IsChild(parent,h);}
 public static IntPtr Focus(IntPtr h){uint pid;uint t=GetWindowThreadProcessId(h,out pid);var g=new GUI();g.size=Marshal.SizeOf(typeof(GUI));if(t==0||!GetGUIThreadInfo(t,ref g))throw new InvalidOperationException("Owned GUI thread focus unavailable");return g.focus;}
 public static void SetText(IntPtr h,string text){UIntPtr ret;if(Write(h,12,IntPtr.Zero,text,2,3000,out ret)==IntPtr.Zero || ret==UIntPtr.Zero)throw new InvalidOperationException("WM_SETTEXT failed");}
 public static long Number(IntPtr h,uint msg,long w){UIntPtr ret;if(Query(h,msg,new IntPtr(w),IntPtr.Zero,2,3000,out ret)==IntPtr.Zero)throw new InvalidOperationException("Owned message timed out");return unchecked((long)ret.ToUInt64());}
 public static string Text(IntPtr h,int index){int len=(int)Number(h,index<0?14u:0x18au,Math.Max(index,0));if(len<0||len>65536)throw new InvalidOperationException("Invalid fixture text length");var s=new StringBuilder(len+1);UIntPtr ret;if(Read(h,index<0?13u:0x189u,new IntPtr(index<0?s.Capacity:index),s,2,3000,out ret)==IntPtr.Zero)throw new InvalidOperationException("Reading owned control failed");return s.ToString();}
}
'@
# Windows PowerShell 5.1 source remains ASCII. Files and controls contain actual Korean.
$name=(-join [char[]](0xd68c,0xc758,0xb85d))
$initials=(-join [char[]](0x314e,0x3147,0x3139))
function WaitUntil([scriptblock]$condition,[string]$failure){
 $sw=[Diagnostics.Stopwatch]::StartNew()
 do { if(& $condition){return};Start-Sleep -Milliseconds 25 } while($sw.ElapsedMilliseconds -lt 4000)
 throw $failure
}
function PostOwned([IntPtr]$h,[uint32]$msg,[long]$w=0,[long]$l=0){
 if(![InlineStickerProbe]::PostMessageW($h,$msg,[IntPtr]$w,[IntPtr]$l)){throw "Posting owned message $msg failed"}
}
function Stroke([IntPtr]$h,[int]$key){PostOwned $h 0x100 $key 1;PostOwned $h 0x101 $key 3221225473}
function FindDialog {return [InlineStickerProbe]::Find($script:p.Id,'#32770')}
function Child([IntPtr]$h,[int]$id){
 $child=[InlineStickerProbe]::GetDlgItem($h,$id)
 if(![PickerProbe]::Child($child,$script:p.Id,$h) -or ![InlineStickerProbe]::IsWindowVisible($child)){throw "Owned child $id not visible"}
 return $child
}
function OpenPicker {
 PostOwned $script:hwnd 0x111 242
 WaitUntil {$h=FindDialog;[PickerProbe]::Owned($h,$script:p.Id,$script:hwnd) -and [InlineStickerProbe]::IsWindowVisible($h) -and [PickerProbe]::Text($h,-1) -ceq 'Quick Open'} 'Owned Quick Open did not open'
 $script:dialog=FindDialog
 if([PickerProbe]::IsWindowEnabled($script:hwnd)){throw 'Picker did not disable its owner'}
 $script:edit=Child $script:dialog 11;$script:list=Child $script:dialog 13;$script:status=Child $script:dialog 14
 if([PickerProbe]::Focus($script:dialog) -ne $script:edit){throw 'Search field did not receive initial focus'}
}
function AssertAccessible([IntPtr]$h,$type,[string]$label){
 $element=[System.Windows.Automation.AutomationElement]::FromHandle($h);$a=$element.Current
 if($a.ProcessId -ne $script:p.Id -or $a.IsOffscreen -or $a.ControlType -ne $type -or $a.Name -cne $label){throw "Wrong UIA control: expected $label ($type), saw '$($a.Name)' ($($a.ControlType))"}
}
function SetQuery([string]$query,[int]$expect){
 [PickerProbe]::SetText($script:edit,$query)
 WaitUntil {([PickerProbe]::Number($script:list,0x18b,0)) -eq $expect} "Filter did not return $expect notes"
}
function WaitClosed {
 WaitUntil {([InlineStickerProbe]::IsWindowVisible($script:dialog) -eq $false) -and [PickerProbe]::IsWindowEnabled($script:hwnd)} 'Owned picker did not finish'
}
function Row {return [PickerProbe]::Number($script:list,0x188,0)}
function Rect([IntPtr]$h){$r=New-Object InlineStickerProbe+RECT;if(![InlineStickerProbe]::GetWindowRect($h,[ref]$r)){throw 'Owned window geometry missing'};return $r}
function Picture([IntPtr]$h){
 $r=Rect $h;$b=[Drawing.Bitmap]::new($r.R-$r.L,$r.B-$r.T,[Drawing.Imaging.PixelFormat]::Format24bppRgb)
 try{
  $g=[Drawing.Graphics]::FromImage($b);$dc=$g.GetHdc()
  try{if(![InlineStickerProbe]::PrintWindow($h,$dc,2)){throw 'Capture of owned HWND failed'}}finally{$g.ReleaseHdc($dc);$g.Dispose()}
  return $b
 }catch{$b.Dispose();throw}
}
function CapturePicker([string]$label){
 $r=Rect $script:dialog;$whole=Picture $script:dialog
 try{
  $whole.Save((Join-Path $case ($label+'-dialog.png')),[Drawing.Imaging.ImageFormat]::Png)
  foreach($id in 10,11,12,13,14,1,2){
   $child=Child $script:dialog $id;$cr=Rect $child
   if($cr.L -lt $r.L -or $cr.T -lt $r.T -or $cr.R -gt $r.R -or $cr.B -gt $r.B){throw "Dialog child $id was clipped"}
   $part=Picture $child
   try{
    $part.Save((Join-Path $case ("$label-child-$id.png")),[Drawing.Imaging.ImageFormat]::Png)
    if($id -eq 11 -or $id -eq 13){
     # Sample an interior swath through the first label rather than counting borders.
     $lo=255;$hi=0
     for($y=4;$y -lt [Math]::Min(30,$part.Height-4);$y++){for($x=6;$x -lt [Math]::Min(140,$part.Width-5);$x++){
      $c=$part.GetPixel($x,$y);$v=($c.R+$c.G+$c.B)/3;$lo=[Math]::Min($lo,$v);$hi=[Math]::Max($hi,$v)
     }}
     if($hi-$lo -lt 45){throw "Blank or unreadable native child capture: $id"}
    }
    $g=[Drawing.Graphics]::FromImage($whole);try{$g.DrawImageUnscaled($part,$cr.L-$r.L,$cr.T-$r.T)}finally{$g.Dispose()}
   }finally{$part.Dispose()}
  }
  $whole.Save((Join-Path $case ($label+'.png')),[Drawing.Imaging.ImageFormat]::Png)
 }finally{$whole.Dispose()}
}
$uiaReady=$false
foreach($theme in 'light','dark'){foreach($width in 560,340){
 $case=Join-Path $out "$theme-$width";$notes=Join-Path $case 'notes'
 $one=Join-Path $notes 'north\first';$two=Join-Path $notes 'south\second'
 New-Item -ItemType Directory -Force $one,$two|Out-Null
 $original=Join-Path $notes 'Welcome.md';$first=Join-Path $one ($name+'.md');$other=Join-Path $two ($name+'.md')
 $fixture=Join-Path $root 'tests/fixtures/file-tree/projects/Plan.md'
 Copy-Item -LiteralPath $fixture -Destination $original
 [IO.File]::WriteAllText($first,"# $name`r`n`r`nNorthern record.`r`n",[Text.UTF8Encoding]::new($true))
 [IO.File]::WriteAllText($other,"# $name`n`nSouthern record.`n",[Text.UTF8Encoding]::new($false))
 $hashes=@{};foreach($f in $original,$first,$other){$hashes[$f]=(Get-FileHash -LiteralPath $f).Hash}
 $state=Join-Path $case 'state.json';$script:metrics=Join-Path $case 'live.json';$script:viewerModeArgs=@('--notes-dir',('"'+$notes+'"'),'--read-only')
 @{x=120;y=100;width=700;height=600;pinned=$false;light=($theme -eq 'light');selected=$original}|ConvertTo-Json|Set-Content $state
 $script:p=$null;$script:dialog=[IntPtr]::Zero
 try{
  Launch
  $m=Metrics 'initial'
  if($m.light -ne ($theme -eq 'light') -or @($m.tree.rows|Where-Object depth -gt 0).Count -ne 0){throw 'Wrong theme or fixture did not start collapsed'}
  if(![InlineStickerProbe]::SetWindowPos($script:hwnd,[IntPtr]::Zero,0,0,[int][Math]::Round($width*$m.scale),[int][Math]::Round(520*$m.scale),0x16)){throw 'Could not size fixture owner'}
  $tree=Child $script:hwnd 102
  Message 0x100 9
  if([PickerProbe]::Focus($script:hwnd) -ne $tree){throw 'Expected Explorer focus before opening picker'}
  OpenPicker
  if(!$uiaReady){
   $null=[System.Windows.Automation.AutomationElement]::FromHandle($script:list).Current.ControlType
   [System.Windows.Automation.ClientSettings]::RegisterClientSideProviderAssembly([Reflection.AssemblyName]::new('UIAutomationClientsideProviders, Version=4.0.0.0, Culture=neutral, PublicKeyToken=31bf3856ad364e35'))
   $uiaReady=$true
  }
  AssertAccessible $script:edit ([System.Windows.Automation.ControlType]::Edit) 'Search notes'
  AssertAccessible $script:list ([System.Windows.Automation.ControlType]::List) 'Matching notes'
  SetQuery 'no-such-note' 0
  if([PickerProbe]::Text($script:status,-1) -cne 'No matching notes' -or [PickerProbe]::IsWindowEnabled((Child $script:dialog 1))){throw 'Empty state did not explain and disable Open'}
  # The marker is posted after the Enter action so the next query cannot race
  # activation against the empty result set.
  Send $script:edit 0x100 13 1;Send $script:edit 0x101 13 3221225473
  PostOwned $script:edit 0x102 120
  WaitUntil {[PickerProbe]::Text($script:edit,-1).Contains('x')} 'Enter on empty results closed or disabled the picker'
  SetQuery $initials 2
  $a=[PickerProbe]::Text($script:list,0);$b=[PickerProbe]::Text($script:list,1)
  $distinctFolders=($a.Contains('first') -and $b.Contains('second')) -or ($a.Contains('second') -and $b.Contains('first'))
  if(!$distinctFolders -or !$a.Contains($name) -or !$b.Contains($name) -or $a -ceq $b){throw "Duplicate results lack distinct directory labels: $a / $b"}
  Stroke $script:edit 40;WaitUntil {(Row) -eq 1} 'Down did not move to the second match'
  Stroke $script:edit 38;WaitUntil {(Row) -eq 0} 'Up did not return to the first match'
  # Both bracketing and an IME result arriving after keydown must suppress activation.
  # This is message ordering coverage, not a claim about an installed keyboard/IME.
  PostOwned $script:edit 0x10d;Stroke $script:edit 27;PostOwned $script:edit 0x10e;PostOwned $script:edit 0x101 0xe5 3221225473
  PostOwned $script:edit 0x100 13 1;PostOwned $script:edit 0x10f 0 0x800;PostOwned $script:edit 0x101 13 3221225473
  Stroke $script:edit 40;WaitUntil {(Row) -eq 1} 'Candidate Enter/Escape closed picker or consumed a subsequent navigation key'
  CapturePicker 'results'
  $rr=Rect $script:dialog;$actualWidth=($rr.R-$rr.L)/$m.scale
  if([Math]::Abs($actualWidth-$width) -gt 2){throw "Wrong dialog width: expected $width DIP, saw $actualWidth"}
  $script:p.Refresh();$cpu=$script:p.TotalProcessorTime.TotalMilliseconds;$clock=[Diagnostics.Stopwatch]::StartNew();Start-Sleep -Milliseconds 1200;$script:p.Refresh()
  $profile=[ordered]@{theme=$theme;width_dip=$actualWidth;scale=$m.scale;modal_interval_ms=$clock.ElapsedMilliseconds;modal_cpu_ms=$script:p.TotalProcessorTime.TotalMilliseconds-$cpu;modal_private_bytes=$script:p.PrivateMemorySize64;modal_working_set_bytes=$script:p.WorkingSet64}
  Stroke $script:edit 27;WaitClosed
  $cancel=Metrics 'cancelled'
  if($cancel.selected -cne $m.selected -or [PickerProbe]::Focus($script:hwnd) -ne $tree -or @($cancel.tree.rows|Where-Object depth -gt 0).Count){throw 'Cancel changed current note, expanded a branch or lost Explorer focus'}
  OpenPicker;SetQuery $initials 2
  Stroke $script:edit 40;WaitUntil {(Row) -eq 1} 'Expected the second duplicate'
  $expected=if($b.Contains('second')){$other}else{$first}
  if($theme -eq 'light'){
   Stroke $script:edit 13
  }else{
   # Real listbox mouse messages at the second row, not a fabricated notification.
   $h=[PickerProbe]::Number($script:list,0x1a1,0);if($h -le 0){throw 'Native list row height unavailable'}
   $point=[long](8 -bor (([int]($h*1.5)) -shl 16));PostOwned $script:list 0x201 1 $point;PostOwned $script:list 0x202 0 $point;PostOwned $script:list 0x203 1 $point;PostOwned $script:list 0x202 0 $point
  }
  WaitClosed;$opened=Metrics 'opened'
  $active=$opened.tree.rows[$opened.tree.cursor].path.Replace('\\?\','')
  if($active -ine $expected -or $opened.selected -cne $name){throw "Wrong duplicate opened: expected $expected; selected $active"}
  Start-Sleep -Milliseconds 250;$quiet=Metrics 'idle-before';Start-Sleep -Milliseconds 1000;$idle=Metrics 'idle-after'
  $profile.after_close_parent_idle_paints=$idle.paint_count-$quiet.paint_count
  if($profile.after_close_parent_idle_paints -or $idle.animation_active){throw 'Owner kept repainting after closing picker'}
  $profile|ConvertTo-Json|Set-Content (Join-Path $case 'idle.json')
  CloseOwned
  $saved=([IO.File]::ReadAllText($state)|ConvertFrom-Json).selected
  if(!$saved -or $saved.Replace('\\?\','') -ine $expected){throw 'Persisted selection was not the exact activated duplicate'}
  foreach($f in $original,$first,$other){if((Get-FileHash -LiteralPath $f).Hash -ne $hashes[$f]){throw "Source changed during navigation: $f"}}
 }catch{
  # Preserve the failing assertion. A live Quick Open is not a Save/Discard decision.
  if($script:p -and !$script:p.HasExited){CrashOwned}
  throw
 }finally{
  if($script:p -and !$script:p.HasExited){
   $h=FindDialog;if([PickerProbe]::Owned($h,$script:p.Id,$script:hwnd)){PostOwned $h 0x10}
   CloseOwned
  }
 }
}}
# A separate editable workspace exercises the same picker from a live RichEdit.
# Both cancel points must leave the uncommitted bytes available for a retry.
function DirtyParagraph([string]$replacement){
 $m=Metrics 'before-typing';$para=@($m.inline.paragraphs|Where-Object {$_.supported -and $_.kind -eq 'Paragraph'})[0]
 if(!$para){throw 'Editable fixture paragraph missing'}
 $x=[int][Math]::Round(($para.x+16)*$m.scale);$y=[int][Math]::Round(($para.y+$para.height/2)*$m.scale)
 $at=[long]$x -bor ([long]$y -shl 16);Message 0x201 1 $at;Message 0x202 0 $at
 $m=Metrics 'before-replacement';if(!$m.inline.active){throw 'Fixture paragraph did not activate'}
 SelectRange 0 $m.inline.input_units;TypeText $replacement;Message 0x8021 3
 $m=Metrics 'dirty';if(!$m.inline.dirty -or !(Working $m).Contains($replacement)){throw 'Fixture edit did not reach working checkpoint'}
 return (Working $m)
}
function GuardedSwitch([string]$query,[int]$choice){
 OpenPicker;SetQuery $query 1;Stroke $script:edit 13
 WaitUntil {
  $h=FindDialog
  [PickerProbe]::Owned($h,$script:p.Id,$script:hwnd) -and [InlineStickerProbe]::IsWindowVisible($h) -and
   [InlineStickerProbe]::GetDlgItem($h,6) -ne [IntPtr]::Zero -and [InlineStickerProbe]::GetDlgItem($h,7) -ne [IntPtr]::Zero
 } 'Quick Open did not present the save/discard/cancel guard'
 $h=FindDialog;PostOwned $h 0x111 $choice
 WaitUntil {[PickerProbe]::IsWindowEnabled($script:hwnd) -and ![InlineStickerProbe]::IsWindowVisible($h)} 'Switch guard did not finish'
}
$case=Join-Path $out 'dirty-inline';$notes=Join-Path $case 'notes';$nested=Join-Path $notes 'team'
New-Item -ItemType Directory -Force $nested|Out-Null
$theme='light';$original=Join-Path $notes 'Welcome.md';$other=Join-Path $nested ($name+'.md')
$source="# Welcome`r`n`r`nKeep this original.`r`n";$dest="# $name`n`nMeeting record.`n"
[IO.File]::WriteAllText($original,$source,[Text.UTF8Encoding]::new($true));[IO.File]::WriteAllText($other,$dest,[Text.UTF8Encoding]::new($false))
$before=(Get-FileHash -LiteralPath $original).Hash;$otherBefore=(Get-FileHash -LiteralPath $other).Hash
$state=Join-Path $case 'state.json';$script:metrics=Join-Path $case 'live.json';$script:viewerModeArgs=@('--notes-dir',('"'+$notes+'"'),'--inline-edit')
@{x=120;y=100;width=720;height=600;pinned=$false;selected=$original}|ConvertTo-Json|Set-Content $state
$script:p=$null
try{
 Launch
 $working=DirtyParagraph 'Keep this draft across the picker.'
 $rich=Child $script:hwnd 101
 if([PickerProbe]::Focus($script:hwnd) -ne $rich){throw 'Expected keyboard focus in active paragraph'}
 OpenPicker;SetQuery $initials 1;Stroke $script:edit 27;WaitClosed
 $m=Metrics 'dirty-picker-cancel'
 if(!$m.inline.active -or !$m.inline.dirty -or [PickerProbe]::Focus($script:hwnd) -ne $rich -or (Working $m) -cne $working){throw 'Cancelling the picker lost the active paragraph, focus, or draft'}
 GuardedSwitch $initials 2
 $m=Metrics 'dirty-switch-cancel'
 if($m.selected -cne 'Welcome' -or !$m.inline.dirty -or (Working $m) -cne $working -or (Get-FileHash -LiteralPath $original).Hash -ne $before){throw 'Cancelling the switch guard lost or saved working bytes'}
 GuardedSwitch $initials 6
 $m=Metrics 'dirty-switch-save'
 if($m.selected -cne $name -or (ReadSource $original) -cne $working -or (Get-FileHash -LiteralPath ($original+'.bak')).Hash -ne $before){throw 'Save on retry did not preserve original backup and open chosen note'}
 $null=DirtyParagraph 'Discard this isolated change.'
 GuardedSwitch 'Welcome' 7
 $m=Metrics 'dirty-switch-discard'
 if($m.selected -cne 'Welcome' -or (Get-FileHash -LiteralPath $other).Hash -ne $otherBefore){throw 'Discard changed the nested note or selected a wrong file'}
 CloseOwned
}catch{
 if($script:p -and !$script:p.HasExited){CrashOwned}
 throw
}finally{
 if($script:p -and !$script:p.HasExited){
  $h=FindDialog;if([PickerProbe]::Owned($h,$script:p.Id,$script:hwnd)){PostOwned $h 0x10}
  CloseOwned 7
 }
}
Write-Output "Quick Open proofs: $out"
Write-Output 'Ctrl+P exercised at WM_COMMAND 242; posting key messages does not set the real Ctrl modifier. No foreground input, physical IME, or modal child paint counters were used.'
