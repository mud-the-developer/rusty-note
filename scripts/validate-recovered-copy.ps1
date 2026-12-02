param([string]$Binary='target/release/rusty-note.exe')
# Windows PowerShell 5.1/pwsh. No global keystrokes, clipboard access, or user notes.
. (Join-Path $PSScriptRoot 'validate-inline-sticker.ps1') -Binary $Binary -HelpersOnly
$out=Join-Path $root ('target/recovered-copy/'+[guid]::NewGuid().ToString('N'))
$utf8=[Text.UTF8Encoding]::new($false,$true)
$korean=-join [char[]]@(0xbcf5,0xad6c) # Korean for recovery; keep the script itself ASCII.
$theme='dark'
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class RecoveredCopyProbe {
 delegate bool Visit(IntPtr child,IntPtr data);
 [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h,Visit visit,IntPtr data);
 [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h,uint command);
 [DllImport("user32.dll")] static extern IntPtr GetParent(IntPtr h);
 [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr h);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassNameW(IntPtr h,StringBuilder b,int n);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowTextW(IntPtr h,StringBuilder b,int n);
 [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageTimeoutW",ExactSpelling=true)]
 static extern IntPtr SetText(IntPtr h,uint m,IntPtr w,string l,uint flags,uint timeout,out UIntPtr result);
 public static bool IsCopyDialog(IntPtr dialog,IntPtr app) {
  if(dialog==IntPtr.Zero || GetWindow(dialog,4)!=app)return false;
  var title=new StringBuilder(128);GetWindowTextW(dialog,title,title.Capacity);
  return title.ToString()=="Save draft as new Markdown";
 }
 public static bool FileName(IntPtr dialog,string name) {
  // Windows 11 hosts Edit 1001 under a DirectUI combo. Older shell versions expose cmb13.
  IntPtr edit=IntPtr.Zero; int count=0;
  EnumChildWindows(dialog,(h,arg)=>{
   var c=new StringBuilder(32);GetClassNameW(h,c,c.Capacity);
   if(c.ToString().Equals("Edit",StringComparison.OrdinalIgnoreCase))for(var p=GetParent(h);p!=dialog && p!=IntPtr.Zero;p=GetParent(p)){
    var parentClass=new StringBuilder(64);GetClassNameW(p,parentClass,parentClass.Capacity);
    if(GetDlgCtrlID(p)==1148 || (GetDlgCtrlID(h)==1001 && parentClass.ToString()=="ComboBox")){edit=h;count++;break;}
   }
   return true;
  },IntPtr.Zero);
  if(count==0)return false;
  UIntPtr result;
  if(count!=1 || SetText(edit,0x000c,IntPtr.Zero,name,2,5000,out result)==IntPtr.Zero || result==UIntPtr.Zero)
   throw new InvalidOperationException("Could not set the owned native save dialog's filename");
  return true;
 }
 public static void Preedit(IntPtr edit,string text) {
  UIntPtr result;
  if(SetText(edit,0x00c2,(IntPtr)1,text,2,5000,out result)==IntPtr.Zero)
   throw new InvalidOperationException("Owned RichEdit EM_REPLACESEL timed out");
 }
}
'@
function ClickBody($m,$item){
 $x=[int][math]::Round(($item.x+10)*$m.scale);$y=[int][math]::Round(($item.y+$item.height/2)*$m.scale)
 $xy=[long]$x -bor ([long]$y -shl 16);Message 0x201 1 $xy;Message 0x202 0 $xy
}
function ExpectActive($m,$start){
 if(!$m.inline.active -or !$m.inline.focused -or $m.inline.active_source.start -ne $start){throw "Wrong recovered paragraph: $($m.error)"}
 $child=[InlineStickerProbe]::GetDlgItem($script:hwnd,101)
 if($child -eq [IntPtr]::Zero){throw 'Missing owned RichEdit'}
 return $child
}
function SelectAllUnits($m){
 $child=[InlineStickerProbe]::GetDlgItem($script:hwnd,101);$count=[int]$m.inline.input_units
 Send $child 0x00b1 0 $count
 $r=[UIntPtr]::Zero
 if([InlineStickerProbe]::SendMessageTimeoutW($child,0x00b0,[IntPtr]::Zero,[IntPtr]::Zero,2,5000,[ref]$r) -eq [IntPtr]::Zero -or $r.ToUInt64() -ne ([long]$count -shl 16)){throw 'Native selection did not select the recovered text'}
}
function ChooseCopy([string]$path){
 if(![InlineStickerProbe]::PostMessageW($script:hwnd,0x111,[IntPtr]243,[IntPtr]::Zero)){throw 'Could not post Save draft as new Markdown'}
 $clock=[Diagnostics.Stopwatch]::StartNew();$dialog=[IntPtr]::Zero
 do{
  $dialog=[InlineStickerProbe]::Find($script:p.Id,'#32770')
  if([RecoveredCopyProbe]::IsCopyDialog($dialog,$script:hwnd) -and [InlineStickerProbe]::IsWindowVisible($dialog)){break}
  if($clock.ElapsedMilliseconds -gt 5000){throw 'Owned native copy dialog did not open'}
  Start-Sleep -Milliseconds 25
 }while($true)
 $id=2
 if($path){
  $clock.Restart()
  while(![RecoveredCopyProbe]::FileName($dialog,$path)){
   if($clock.ElapsedMilliseconds -ge 3000){throw 'Filename control did not appear in the owned save dialog'}
   Start-Sleep -Milliseconds 25
  }
  $id=1
 }
 if(![InlineStickerProbe]::PostMessageW($dialog,0x111,[IntPtr]$id,[IntPtr]::Zero)){throw 'Could not activate owned dialog button'}
 $clock.Restart()
 while([InlineStickerProbe]::IsWindowVisible($dialog)){
  if($clock.ElapsedMilliseconds -gt 5000){throw 'Native copy dialog did not finish'}
  Start-Sleep -Milliseconds 25
 }
}
function Exact([string]$path,[string]$expected){
 $got=$utf8.GetString([IO.File]::ReadAllBytes($path))
 if(![string]::Equals($expected,$got,[StringComparison]::Ordinal)){throw "File differs in exact UTF-8: $path"}
}
function Association($m){
 $assoc=([IO.File]::ReadAllText($state)|ConvertFrom-Json).inline_draft
 if(!$assoc -or !$m.inline.dirty -or $assoc.directory -cne $m.inline.directory -or $assoc.directory -cne $draftDir -or $assoc.original -cne $originalIdentity){throw 'Draft association or dirty state changed'}
 if([IO.File]::Exists($original) -or [IO.File]::Exists($original+'.bak')){throw 'Missing original or backup was recreated'}
}
foreach($mode in @('markdown-only','pending-companion')){
 $case=Join-Path $out $mode;$notes=Join-Path $case 'notes';$copies=Join-Path $case 'copies'
 New-Item -ItemType Directory -Force $notes,$copies|Out-Null
 $original=Join-Path $notes ($korean+'.md');$other=Join-Path $case 'unused-drop.md'
 $state=Join-Path $case 'state.json';$script:metrics=Join-Path $case 'live.json'
 $script:viewerModeArgs=@('--notes-dir',('"'+$notes+'"'));$script:p=$null
 $before=([string][char]0xfeff)+"# First`r`n`r`nSecond`n"
 [IO.File]::WriteAllText($state,'{"x":120,"y":100,"width":620,"height":620,"pinned":false,"sidebar_open":false}',$utf8)
 [IO.File]::WriteAllText($other,'# Isolated diagnostic file',$utf8)
 try{
  Launch -WithoutFile
  $m=Metrics 'welcome';$first=@($m.inline.paragraphs|Where-Object supported)[0]
  ClickBody $m $first;Message 0x111 200;Message 0x111 243
  $m=Metrics 'welcome-inert';if($m.inline.active -or $m.inline.directory -or @(Get-ChildItem -LiteralPath $notes -Filter '*.md').Count){throw 'Welcome accepted an edit or export'}
  CloseOwned
  [IO.File]::WriteAllText($original,$before,$utf8);Launch
  Message 0x111 200;$m=Metrics 'initial-heading';SelectAllUnits $m;TypeText 'Draft'
  if($mode -eq 'markdown-only'){Message 0x111 203}else{
   Message 0x111 233;$m=Metrics 'second';$h=ExpectActive $m (@($m.inline.paragraphs)[1].start)
   SelectAllUnits $m;Send $h 0x010d;[RecoveredCopyProbe]::Preedit($h,$korean)
   Message 0x111 243 # active preedit must not enter the modal dialog
  }
  Message 0x8021 3;$m=Metrics 'checkpoint';$draftDir=$m.inline.directory
  $originalIdentity=([IO.File]::ReadAllText($state)|ConvertFrom-Json).inline_draft.original
  if(![string]::Equals((Working $m),$before.Replace('First','Draft'),[StringComparison]::Ordinal)){throw 'Unexpected baseline working Markdown'}
  if($m.inline.pending -ne ($mode -eq 'pending-companion')){throw 'Did not establish expected checkpoint kind'}
  Exact $original $before;CrashOwned
  $moved=Join-Path $case 'moved.md';[IO.File]::Move($original,$moved)
  Launch -WithoutFile;$m=Metrics 'recovered';Association $m
  $script:p.Refresh()
  if(!$script:p.MainWindowTitle.EndsWith([IO.Path]::GetFileNameWithoutExtension($original),[StringComparison]::Ordinal)){throw 'Recovered document lost its title'}
  if($m.inline.blocked -or $m.inline.pending -ne ($mode -eq 'pending-companion')){throw 'Unexpected recovery trust/pending state'}
  $paragraphs=@($m.inline.paragraphs|Where-Object supported)
  if($paragraphs.Count -ne 2){throw 'Draft scene not restored'}
  if($mode -eq 'markdown-only'){
   Message 0x111 200;$m=Metrics 'keyboard-active';$null=ExpectActive $m $paragraphs[0].start
   ClickBody $m $paragraphs[1];$m=Metrics 'mouse-active'
  }else{
   Message 0x111 243 # pending recovered preedit is not a current Markdown projection
   $m=Metrics 'pending-copy-refused';if(!$m.inline.pending -or !$m.error){throw 'Pending input not retained'}
  }
  $null=ExpectActive $m $paragraphs[1].start;SelectAllUnits $m;TypeText ($korean+' copy')
  $expected=$before.Replace('First','Draft').Replace('Second',($korean+' copy'))
  Message 0x8021 3;$m=Metrics 'repaired';Association $m
  if($m.inline.pending -or ![string]::Equals((Working $m),$expected,[StringComparison]::Ordinal)){throw 'Recovered working text not current'}
  ChooseCopy '';Association (Metrics 'cancelled')
  ChooseCopy $original;$m=Metrics 'original-refused';Association $m;if(!$m.error){throw 'Original identity was not refused'}
  $existing=Join-Path $copies 'existing.md';[IO.File]::WriteAllText($existing,'unchanged',$utf8)
  ChooseCopy $existing;$m=Metrics 'collision';Association $m;Exact $existing 'unchanged';if(!$m.error){throw 'Existing target was not refused'}
  $copy=Join-Path $copies ($korean+' result.md');ChooseCopy $copy
  $m=Metrics 'exported';Association $m;Exact $copy $expected;Exact $moved $before
  Message 0x111 201;$m=Metrics 'original-save-refused';Association $m;if(!$m.error){throw 'Save original did not report conflict'}
  CrashOwned
  if($mode -eq 'pending-companion'){
   $bad=[IO.Path]::Combine($draftDir,'inline-input.json');[IO.File]::WriteAllText($bad,'{}',$utf8)
   Launch -WithoutFile;$m=Metrics 'invalid-companion';ClickBody $m $paragraphs[0];Message 0x111 200;Message 0x111 243
   $m=Metrics 'invalid-blocked';if($m.inline.active -or !$m.inline.pending -or !$m.error){throw 'Untrusted recovery accepted edit/export'}
   Exact $bad '{}';Exact $copy $expected;CrashOwned
  }
  Write-Output "${mode}: recovered document and real shell copy dialog passed"
 }finally{if($script:p -and !$script:p.HasExited){CrashOwned}}
}
Write-Output "Recovery copy artifacts: $out. Native selection checked; no clipboard or physical IME used."
