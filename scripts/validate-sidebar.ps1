param([string]$Binary='target/release/rusty-note.exe')
# Owned HWNDs and target/ copies only; no user notes or foreground-key injection.
. (Join-Path $PSScriptRoot 'validate-inline-sticker.ps1') -Binary $Binary -HelpersOnly
$out=Join-Path $root ('target/sidebar-smoke/'+[Guid]::NewGuid().ToString('N'))
$treeFixture=Join-Path $root 'tests/fixtures/file-tree/projects/Plan.md'
$treeFixtureHash=(Get-FileHash -LiteralPath $treeFixture).Hash
$mixedFixture=Join-Path $root 'tests/fixtures/file-tree/meeting-notes.md'
$mixedHash=(Get-FileHash -LiteralPath $mixedFixture).Hash
# Keep PowerShell 5.1 source ASCII; the actual on-disk and UIA name is Unicode.
$mixedTitle='Y'+[char]0x00e9+' & notes'
$mixedLabel=$mixedTitle+'.md'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$script:uiaReady=$false
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class ExplorerProbe {
 [StructLayout(LayoutKind.Sequential)] struct GUI {
  public int size,flags; public IntPtr active,focus,capture,menu,move,caret;
  public int left,top,right,bottom;
 }
 [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,IntPtr pid);
 [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint thread,ref GUI info);
 delegate bool Callback(IntPtr h,IntPtr arg);
 [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h,Callback callback,IntPtr arg);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassNameW(IntPtr h,System.Text.StringBuilder name,int size);
 [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h,uint command);
 public static bool IsOwnedShellDialog(IntPtr dialog, IntPtr owner) {
  if(dialog==IntPtr.Zero || GetWindow(dialog,4)!=owner)return false; // GW_OWNER
  bool shell=false;
  EnumChildWindows(dialog,(h,arg)=>{
   var name=new System.Text.StringBuilder(128); GetClassNameW(h,name,name.Capacity);
   shell=name.ToString()=="DirectUIHWND"; return !shell;
  },IntPtr.Zero);
  return shell;
 }
 public static IntPtr ForWindow(IntPtr h) {
  var info=new GUI(); info.size=Marshal.SizeOf(typeof(GUI));
  var thread=GetWindowThreadProcessId(h,IntPtr.Zero);
  if(thread==0 || !GetGUIThreadInfo(thread,ref info))throw new InvalidOperationException("Owned thread focus unavailable");
  return info.focus;
 }
}
'@
New-Item -ItemType Directory -Force $out|Out-Null
function NormalPath([string]$path){return $path.Replace('\\?\','').TrimEnd('\')}
function ClickPoint($m,[double]$x,[double]$y,[switch]$Post){
 $px=[int][math]::Round($x*$m.scale);$py=[int][math]::Round($y*$m.scale)
 $packed=[long]$px -bor ([long]$py -shl 16)
 Message 0x201 0 $packed
 if($Post){$null=[InlineStickerProbe]::PostMessageW($script:hwnd,0x202,[IntPtr]::Zero,[IntPtr]$packed)}
 else{Message 0x202 0 $packed;Start-Sleep -Milliseconds 120}
}
function TreeRow($m,[string]$name){
 $rows=@($m.tree.rows|Where-Object {[IO.Path]::GetFileName($_.path) -eq $name})
 if($rows.Count -ne 1){throw "Expected one tree row: $name"}
 return $rows[0]
}
function ClickTree([string]$name,[switch]$Post){
 $m=Metrics 'pick-tree';$row=TreeRow $m $name
 if(!$row.visible){throw "Tree row is not visible: $name"}
 if($null -eq $row.click_x -or $null -eq $row.click_y -or $row.click_x -lt 0 -or $row.click_y -lt 0){throw "Native label point missing: $name"}
 $packed=[long]$row.click_x -bor ([long]$row.click_y -shl 16)
 Send $tree 0x201 1 $packed
 if($Post){
  if(![InlineStickerProbe]::PostMessageW($tree,0x202,[IntPtr]::Zero,[IntPtr]$packed)){throw 'Posting owned tree button-up failed'}
 }else{Send $tree 0x202 0 $packed}
}
function VisibleTree {
 $child=[InlineStickerProbe]::GetDlgItem($script:hwnd,102)
 if($child -eq [IntPtr]::Zero -or ![InlineStickerProbe]::IsWindowVisible($child)){throw 'Visible Explorer child 102 missing'}
 if(!$script:uiaReady){
  # Initialize the managed client on our own HWND before registering the stock Win32 proxies.
  $null=[System.Windows.Automation.AutomationElement]::FromHandle($child).Current.ControlType
  [System.Windows.Automation.ClientSettings]::RegisterClientSideProviderAssembly(
   [Reflection.AssemblyName]::new('UIAutomationClientsideProviders, Version=4.0.0.0, Culture=neutral, PublicKeyToken=31bf3856ad364e35'))
  $script:uiaReady=$true
 }
 $element=[System.Windows.Automation.AutomationElement]::FromHandle($child)
 $info=$element.Current
 if($info.ProcessId -ne $script:p.Id -or $info.NativeWindowHandle -ne $child.ToInt64() -or $info.ClassName -cne 'SysTreeView32' -or $info.ControlType -ne [System.Windows.Automation.ControlType]::Tree -or $info.Name -cne 'Explorer' -or $info.IsOffscreen){throw 'Owned Explorer HWND is not an accessible, displayed, named Tree'}
 return $child
}
function AssertHiddenTree {
 $child=[InlineStickerProbe]::GetDlgItem($script:hwnd,102)
 if($child -ne [IntPtr]::Zero -and [InlineStickerProbe]::IsWindowVisible($child)){throw 'Hidden sidebar left its native Explorer visible'}
}
function TreeItem($parent,[string]$name){
 $condition=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::NameProperty,$name)
 $item=$parent.FindFirst([System.Windows.Automation.TreeScope]::Children,$condition)
 if($null -ne $item -and ($item.Current.ControlType -ne [System.Windows.Automation.ControlType]::TreeItem -or $item.Current.Name -cne $name)){throw "Not the expected accessible TreeItem: $name"}
 return $item
}
function AssertSelected($item,[string]$name){
 if(!$item -or !$item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Current.IsSelected){throw "Native tree selection is not $name"}
}
function ExpandAccessibleFolder($rootItem){
 $folder=TreeItem $rootItem 'projects'
 if(!$folder){throw 'Accessible projects folder missing'}
 $expand=$folder.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern)
 if($expand.Current.ExpandCollapseState -ne [System.Windows.Automation.ExpandCollapseState]::Collapsed -or (TreeItem $folder 'Plan.md')){throw 'Expected a closed, unloaded accessible folder'}
 $expand.Expand()
 # The native provider can finish Expand before the application publishes children.
 $deadline=[Diagnostics.Stopwatch]::StartNew()
 do{
  $folder=TreeItem $rootItem 'projects'
  if($folder -and (TreeItem $folder 'Plan.md') -and $folder.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Current.ExpandCollapseState -eq [System.Windows.Automation.ExpandCollapseState]::Expanded){return}
  Start-Sleep -Milliseconds 50
 }while($deadline.ElapsedMilliseconds -lt 3000)
 throw 'UIA Expand did not expose projects > Plan.md'
}
function TreeKey([int]$key){Send $tree 0x100 $key}
function AssertFocus([IntPtr]$expected){
 if([ExplorerProbe]::ForWindow($script:hwnd) -ne $expected){throw "Unexpected keyboard focus for the owned GUI thread; expected HWND $expected"}
}
function DriveShellPicker([int]$command,[string[]]$itemNames){
 if(![InlineStickerProbe]::PostMessageW($script:hwnd,0x111,[IntPtr]$command,[IntPtr]::Zero)){throw 'Could not request the shell picker'}
 $deadline=[Diagnostics.Stopwatch]::StartNew()
 do{
  $dialog=[InlineStickerProbe]::Find($script:p.Id,'#32770')
  if([ExplorerProbe]::IsOwnedShellDialog($dialog,$script:hwnd) -and [InlineStickerProbe]::IsWindowVisible($dialog)){break}
  Start-Sleep -Milliseconds 50
 }while($deadline.ElapsedMilliseconds -lt 5000)
 try{
  if(![ExplorerProbe]::IsOwnedShellDialog($dialog,$script:hwnd) -or ![InlineStickerProbe]::IsWindowVisible($dialog)){throw 'Owned, visible common shell dialog missing'}
  if($itemNames){
   $picker=[System.Windows.Automation.AutomationElement]::FromHandle($dialog)
   $item=$null;$deadline.Restart()
   do{
    foreach($name in $itemNames){
     $condition=[System.Windows.Automation.AndCondition]::new(
      [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::NameProperty,$name),
      [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::ListItem))
     $item=$picker.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$condition)
     if($item){break}
    }
    if(!$item){Start-Sleep -Milliseconds 50}
   }while(!$item -and $deadline.ElapsedMilliseconds -lt 3000)
   if(!$item){throw "The shell picker did not show the requested fixture: $itemNames"}
   $item.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
  }
  $button=if($itemNames){1}else{2}
  $null=[InlineStickerProbe]::PostMessageW($dialog,0x111,[IntPtr]$button,[IntPtr]::Zero)
  $deadline.Restart()
  while([InlineStickerProbe]::IsWindowVisible($dialog) -and $deadline.ElapsedMilliseconds -lt 3000){Start-Sleep -Milliseconds 50}
  if([InlineStickerProbe]::IsWindowVisible($dialog)){throw 'Shell picker did not finish the requested action'}
 }finally{
  if($dialog -ne [IntPtr]::Zero -and [InlineStickerProbe]::IsWindowVisible($dialog)){$null=[InlineStickerProbe]::PostMessageW($dialog,0x111,[IntPtr]2,[IntPtr]::Zero)}
 }
}
function AssertTreeCapture([string]$label,$m){
 # A successful PrintWindow call alone does not prove it drew the common control.
 $row=TreeRow $m 'projects'
 if(!$row.visible){throw 'No visible folder label to inspect in the Explorer capture'}
 $origin=[InlineStickerProbe]::ClientOrigin($script:hwnd);$child=New-Object InlineStickerProbe+RECT
 if(![InlineStickerProbe]::GetWindowRect($tree,[ref]$child)){throw 'Capture geometry unavailable'}
 $raw=[Drawing.Bitmap]::new((Join-Path $case ($label+'-tree.png')))
 try{
  $whole=[Drawing.Bitmap]::new((Join-Path $case ($label+'.png')))
  try{
   $min=255;$max=0
   for($y=[math]::Max(0,$row.click_y-[int](6*$m.scale));$y -le [math]::Min($raw.Height-1,$row.click_y+[int](6*$m.scale));$y++){
    for($x=[math]::Max(0,$row.click_x-[int](12*$m.scale));$x -le [math]::Min($raw.Width-1,$row.click_x+[int](12*$m.scale));$x++){
     $pixel=$raw.GetPixel($x,$y);$composed=$whole.GetPixel($x+$child.L-$origin.X,$y+$child.T-$origin.Y)
     if($pixel.ToArgb() -ne $composed.ToArgb()){throw "Composite omitted actual Explorer pixels: $label"}
     $luma=[int](($pixel.R+$pixel.G+$pixel.B)/3);$min=[math]::Min($min,$luma);$max=[math]::Max($max,$luma)
    }
   }
   if($max-$min -lt 40){throw "Explorer label was blank or unreadable in the owned capture: $label"}
  }finally{$whole.Dispose()}
 }finally{$raw.Dispose()}
}
foreach($mode in @('inline','read-only','editor')){
 foreach($theme in @('dark','light')){
  $case=Join-Path $out ($mode+'-'+$theme);$notes=Join-Path $case 'notes'
  $projects=Join-Path $notes 'projects';New-Item -ItemType Directory -Force $projects|Out-Null
  $original=Join-Path $notes 'Welcome.md';$other=Join-Path $projects 'Plan.md'
  $state=Join-Path $case 'state.json';$script:metrics=Join-Path $case 'live.json'
  $plan=ReadSource $treeFixture
  [IO.File]::WriteAllText($other,$plan,[Text.UTF8Encoding]::new($false))
  Copy-Item -LiteralPath $mixedFixture -Destination (Join-Path $notes $mixedLabel)
  [IO.File]::WriteAllText($original,"# Welcome`r`n`r`nA quiet corner for Markdown.`r`n",[Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText((Join-Path $notes 'ignore.txt'),'not a note')
  foreach($index in 1..26){[IO.File]::WriteAllText((Join-Path $notes ('z-note-{0:00}.md' -f $index)),"# Note $index`n")}
  $welcomeHash=(Get-FileHash -LiteralPath $original).Hash
  $directoryArgument=$notes
  if($mode -eq 'editor'){$directoryArgument=Resolve-Path -Relative $notes}
  $script:viewerModeArgs=@('--notes-dir',('"'+$directoryArgument+'"'))
  if($mode -eq 'read-only'){$script:viewerModeArgs+='--read-only'}
  if($mode -eq 'editor'){$script:viewerModeArgs+='--editor'}
  @{x=120;y=100;width=780;height=760;pinned=$false;selected=$original}|ConvertTo-Json|Set-Content $state
  try{
   Launch
   $m=Metrics 'initial'
   if(!$m.tree.open -or $m.tree.error -or $m.selected -ne 'Welcome'){throw "Initial tree failed: $($m.tree.error)"}
   if((NormalPath $m.tree.root) -ne (NormalPath $notes)){throw 'Wrong initial explorer root'}
   if(@($m.tree.rows|Where-Object {$_.path -like '*.txt'}).Count){throw 'Non-Markdown file leaked into the tree'}
   if(@($m.tree.rows|Where-Object depth -gt 0).Count){throw 'Collapsed directory was eagerly scanned'}
   $tree=VisibleTree
   if($mode -eq 'read-only' -and $theme -eq 'dark'){
    DriveShellPicker 241
    $afterCancel=Metrics 'cancel-folder-picker'
    if($afterCancel.selected -cne $m.selected -or $afterCancel.tree.root -cne $m.tree.root -or !$afterCancel.tree.open){throw 'Cancelling the folder picker changed the active note or Explorer root'}
    # Explorer may hide known file extensions. Both display names denote the same fixture.
    DriveShellPicker 205 @($mixedLabel,$mixedTitle)
    $picked=Metrics 'open-file-picker'
    if($picked.selected -cne $mixedTitle -or $picked.tree.root -cne $m.tree.root){throw 'Open Markdown did not open the selected Unicode file'}
    ClickTree 'Welcome.md'
   }
   $uia=[System.Windows.Automation.AutomationElement]::FromHandle($tree)
   if(!(TreeItem $uia $mixedLabel)){throw "Explorer did not expose the exact label $mixedLabel"}
   ExpandAccessibleFolder $uia
   ClickTree 'projects';$m=Metrics 'label-collapse'
   if((TreeRow $m 'projects').expanded){throw 'Folder label did not collapse on a single click'}
   ClickTree 'projects';$m=Metrics 'expanded'
   if(!(TreeRow $m 'projects').expanded -or (TreeRow $m 'Plan.md').depth -ne 1){throw 'Folder expansion failed'}
   ClickTree 'Plan.md';$m=Metrics 'nested-open'
   if($m.selected -ne 'Plan' -or (NormalPath $m.tree.root) -ne (NormalPath $notes)){throw 'Nested open replaced the explorer root'}
   Message 0x100 0x09;AssertFocus $tree
   TreeKey 0x24;TreeKey 0x25
   $m=Metrics 'keyboard-collapse';if((TreeRow $m 'projects').expanded){throw 'Left did not collapse the folder'}
   TreeKey 0x27;TreeKey 0x28;TreeKey 0x0d
   $m=Metrics 'keyboard-open';if($m.selected -ne 'Plan' -or !(TreeRow $m 'projects').expanded){throw 'Keyboard tree navigation failed'}
   TreeKey 0x28;TreeKey 0x28
   $m=Metrics 'arrow-selection'
   AssertSelected (TreeItem $uia $mixedLabel) $mixedLabel
   if($m.selected -ne 'Plan'){throw 'Moving the native selection opened a different note'}
   if($mode -eq 'editor'){
    # The tree caret is on the mixed note, but Plan is still the active file.
    TreeKey 0x71
    $guarded=Metrics 'rename-blocked'
    if($guarded.selected -ne 'Plan' -or !$guarded.error -or [InlineStickerProbe]::Find($script:p.Id,'RustyNote.Prompt') -ne [IntPtr]::Zero){throw 'F2 targeted an unselected open file'}
   }
   TreeKey 0x0d;$m=Metrics 'enter-activation'
   if($m.selected -cne $mixedTitle){throw 'Enter did not activate the selected Unicode note'}
   Capture 'mixed-activated'
   if($mode -eq 'editor'){
    $null=[InlineStickerProbe]::PostMessageW($tree,0x100,[IntPtr]0x71,[IntPtr]::Zero)
    $clock=[Diagnostics.Stopwatch]::StartNew()
    do{$prompt=[InlineStickerProbe]::Find($script:p.Id,'RustyNote.Prompt');if($prompt -ne [IntPtr]::Zero -and [InlineStickerProbe]::IsWindowVisible($prompt)){break};Start-Sleep -Milliseconds 25}while($clock.ElapsedMilliseconds -lt 3000)
    if($prompt -eq [IntPtr]::Zero){throw 'F2 did not allow the active tree file'}
    try{
     $field=[InlineStickerProbe]::GetDlgItem($prompt,11)
     $value=[System.Windows.Automation.AutomationElement]::FromHandle($field).GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
     if((NormalPath $value) -ne (NormalPath (Join-Path $notes $mixedLabel))){throw "Rename confirmation showed the wrong target: $value"}
    }finally{$null=[InlineStickerProbe]::PostMessageW($prompt,0x111,[IntPtr]2,[IntPtr]::Zero)}
    $null=Metrics 'rename-cancelled'
   }
   if($mode -eq 'inline'){
    # This anchor takes the real link route but cannot launch a browser or another application.
    $link=@($m.inline.paragraphs|Where-Object {$_.kind -eq 'Paragraph' -and !$_.supported})[0]
    $lx=[int]($link.x+4);$ly=[int]($link.y+$link.height/2)
    $hit=[UIntPtr]::Zero
    if([InlineStickerProbe]::SendMessageTimeoutW($script:hwnd,0x8008,[IntPtr]::Zero,[IntPtr]([long]$lx -bor ([long]$ly -shl 16)),2,3000,[ref]$hit) -eq [IntPtr]::Zero -or $hit.ToUInt64() -ne 1){throw 'Expected a real link glyph in the editable note'}
    ClickPoint $m $lx $ly
    $clicked=Metrics 'guarded-link'
    if($clicked.error -notlike '*http*mailto*' -or $clicked.inline.active -or $clicked.inline.dirty){throw 'Link click entered paragraph editing instead of the guarded shell route'}
    Message 0x100 0x09
   }
   TreeKey 0x09;AssertFocus $script:hwnd
   Message 0x100 0x09;AssertFocus $tree
   $position=New-Object InlineStickerProbe+RECT
   if(![InlineStickerProbe]::GetWindowRect($tree,[ref]$position)){throw 'Owned tree bounds missing'}
   $sx=$position.L+10;$sy=$position.T+10
   $docScroll=$m.scroll
   Send $tree 0x20a ([long](-120) -shl 16) ([long]($sx -band 0xffff) -bor ([long]($sy -band 0xffff) -shl 16))
   $m=Metrics 'tree-scrolled'
   if($m.tree.scroll -le 0 -or $m.scroll -ne $docScroll){throw 'Tree wheel did not scroll independently'}
   TreeKey 0x23;AssertSelected (TreeItem $uia 'z-note-26.md') 'z-note-26.md'
   TreeKey 0x24;TreeKey 0x28
   [IO.File]::WriteAllText((Join-Path $projects 'New.md'),'# Notification')
   Start-Sleep -Milliseconds 250
   $m=Metrics 'native-notification';$null=TreeRow $m 'New.md'
   if([IO.Path]::GetFileName($m.tree.rows[$m.tree.cursor].path) -ne 'Plan.md'){throw 'Notification moved keyboard focus to a different note'}
   AssertSelected (TreeItem (TreeItem $uia 'projects') 'Plan.md') 'Plan.md'
   if($m.selected -cne $mixedTitle){throw 'Folder notification activated the keyboard selection'}
   [IO.File]::Delete((Join-Path $projects 'New.md'))
   Start-Sleep -Milliseconds 150
   $m=Metrics 'removed';if(@($m.tree.rows|Where-Object {$_.path -like '*\New.md'}).Count){throw 'Native removal notification failed'}
   TreeKey 0x20;$m=Metrics 'space-activation'
   if($m.selected -ne 'Plan'){throw 'Space did not activate the retained keyboard selection'}
   TreeKey 0x1b;AssertFocus $script:hwnd
   $wide=Metrics 'wide';Capture 'wide'
   AssertTreeCapture 'wide' $wide
   $calls=$wide.font_measurements
   $null=[InlineStickerProbe]::SetWindowPos($script:hwnd,[IntPtr]::Zero,0,0,360,520,0x16)
   Start-Sleep -Milliseconds 150
   $m=Metrics 'narrow';Capture 'narrow'
   AssertTreeCapture 'narrow' $m
   $tree=VisibleTree
   if(!$m.tree.open -or $m.tree.content_x -ge $m.width_dip-100 -or $m.font_measurements -ne $calls){throw 'Narrow tree layout or cached measurement failed'}
   Message 0x111 240;$m=Metrics 'narrow-hidden';Capture 'narrow-hidden'
   if($m.tree.open -or $m.tree.content_x -ne 28){throw 'Sidebar toggle failed'}
   AssertHiddenTree
   CloseOwned;Launch
   $m=Metrics 'restored-hidden'
   if($m.tree.open -or (NormalPath $m.tree.root) -ne (NormalPath $notes)){throw 'Sidebar state was not restored'}
   AssertHiddenTree
   Message 0x111 240
   $null=[InlineStickerProbe]::SetWindowPos($script:hwnd,[IntPtr]::Zero,0,0,780,760,0x16)
   Start-Sleep -Milliseconds 150
   $tree=VisibleTree
   $m=Metrics 'before-restore-expand'
   if(!(TreeRow $m 'projects').expanded){ClickTree 'projects'}
   $m=Metrics 'after-restore-expand'
   if(!(TreeRow $m 'projects').expanded){throw 'Restored tree could not expand'}
   ClickTree 'Plan.md';TreeKey 0x1b
   if($mode -eq 'inline'){
    $m=Metrics 'before-edit';$paragraph=@($m.inline.paragraphs|Where-Object {$_.supported -and $_.kind -eq 'Paragraph'})[0]
    ClickPoint $m ($paragraph.x+20) ($paragraph.y+$paragraph.height/2)
    $m=Metrics 'active';if(!$m.inline.active){throw 'Nested note did not support inline input'}
    SelectRange 0 $m.inline.input_units;TypeText 'Sidebar edited source'
    Message 0x8021 3;$m=Metrics 'dirty'
    if(!$m.inline.dirty -or (ReadSource $other) -cne $plan){throw 'Typing changed the original nested note'}
    $working=Working $m
    ClickTree 'Welcome.md' -Post;Answer 2
    $m=Metrics 'switch-cancelled'
    if($m.selected -ne 'Plan' -or !$m.inline.dirty -or (Working $m) -cne $working){throw 'Cancelling a tree switch lost the draft'}
    ClickTree 'Welcome.md' -Post;Answer 6
    $m=Metrics 'switch-saved'
    if($m.selected -ne 'Welcome' -or (ReadSource $other) -cne $working -or (ReadSource ($other+'.bak')) -cne $plan){throw 'Tree switch Save or backup failed'}
    ClickTree 'Plan.md';TreeKey 0x1b
    $m=Metrics 'before-discard';$paragraph=@($m.inline.paragraphs|Where-Object {$_.supported -and $_.kind -eq 'Paragraph'})[0]
    ClickPoint $m ($paragraph.x+20) ($paragraph.y+$paragraph.height/2)
    $m=Metrics 'discard-active';SelectRange 0 $m.inline.input_units;TypeText 'Discard this working edit'
    ClickTree 'Welcome.md' -Post;Answer 7
    $m=Metrics 'switch-discarded'
    if($m.selected -ne 'Welcome' -or (ReadSource $other) -cne $working){throw 'Discarding a tree switch changed the original'}
   }else{
    if((ReadSource $other) -cne $plan){throw 'Navigation changed a source note'}
   }
   if((Get-FileHash -LiteralPath $original).Hash -ne $welcomeHash){throw 'Unedited CRLF source changed'}
   if((Get-FileHash -LiteralPath (Join-Path $notes $mixedLabel)).Hash -ne $mixedHash){throw 'Unicode mixed note changed during navigation'}
   Start-Sleep -Milliseconds 400
   $quiet=Metrics 'idle-before';$script:p.Refresh();$cpu=$script:p.TotalProcessorTime.TotalMilliseconds
   Start-Sleep -Milliseconds 1500;$script:p.Refresh()
   $delta=$script:p.TotalProcessorTime.TotalMilliseconds-$cpu
   $idle=Metrics 'idle-after'
   if($idle.paint_count -ne $quiet.paint_count -or $idle.animation_active -or $idle.inline.checkpoint_timer){throw 'Unexpected idle render or timer'}
   [PSCustomObject]@{mode=$mode;theme=$theme;interval_ms=1500;cpu_ms=$delta;paints=$idle.paint_count-$quiet.paint_count;working_set_bytes=$script:p.WorkingSet64;private_bytes=$script:p.PrivateMemorySize64}|ConvertTo-Json|Set-Content (Join-Path $case 'profile.json')
   if($mode -eq 'read-only'){
    if($theme -eq 'dark'){
     ClickTree 'Welcome.md'
     DriveShellPicker 241 @('projects')
     $picked=Metrics 'choose-workspace'
     if((NormalPath $picked.tree.root) -ne (NormalPath $projects) -or $picked.selected -ne 'Welcome'){throw 'Choosing a workspace changed the open note or ignored the selected folder'}
    }
    Move-Item -LiteralPath $notes -Destination ($notes+'-moved')
    Start-Sleep -Milliseconds 500
    $quiet=Metrics 'missing-root-before';$script:p.Refresh();$cpu=$script:p.TotalProcessorTime.TotalMilliseconds
    Start-Sleep -Milliseconds 1000;$script:p.Refresh()
    $delta=$script:p.TotalProcessorTime.TotalMilliseconds-$cpu
    $missing=Metrics 'missing-root-after'
    if($missing.paint_count -ne $quiet.paint_count){throw 'Missing root caused an idle repaint loop'}
    [PSCustomObject]@{interval_ms=1000;cpu_ms=$delta;paints=$missing.paint_count-$quiet.paint_count;tree_error=$missing.tree.error}|ConvertTo-Json|Set-Content (Join-Path $case 'missing-root-profile.json')
   }
   CloseOwned
   Write-Output "$mode $theme tree/keyboard/nested-open/scroll/notification/state/idle checks passed"
  }finally{if($script:p -and !$script:p.HasExited){CloseOwned 7}}
 }
}
# Resume an empty workspace, with no positional file and a different last note directory.
$case=Join-Path $out 'empty-workspace';$workspace=Join-Path $case 'workspace';$previous=Join-Path $case 'previous'
New-Item -ItemType Directory -Force $workspace,$previous|Out-Null
$state=Join-Path $case 'state.json';$script:metrics=Join-Path $case 'live.json'
$other=Join-Path $previous 'unused.md';$script:viewerModeArgs=@();$theme='light'
@{notes_dir=$previous;tree_root=$workspace;selected=$null;pinned=$false}|ConvertTo-Json|Set-Content $state
try{
 Launch -WithoutFile
 $empty=Metrics 'welcome'
 if($empty.selected -or !$empty.inline.enabled -or (NormalPath $empty.tree.root) -ne $workspace){throw 'Empty workspace did not open in editable mode'}
 $hint=@($empty.inline.paragraphs|Where-Object kind -eq 'Paragraph')[0]
 if(!$hint){throw 'Welcome instructions missing'}
 ClickPoint $empty ($hint.x+10) ($hint.y+$hint.height/2)
 $afterHint=Metrics 'welcome-click'
 if($afterHint.error -or $afterHint.inline.active -or $afterHint.inline.dirty){throw 'Clicking welcome text tried to edit a nonexistent note'}
 Capture 'welcome'
 Message 0x111 202
 $new=Metrics 'created-in-workspace'
 if(!$new.inline.active -or !(Test-Path -LiteralPath (Join-Path $workspace 'Note-001.md')) -or (Test-Path -LiteralPath (Join-Path $previous 'Note-001.md'))){throw 'New did not start editing a note under the selected workspace'}
 CloseOwned
}finally{if($script:p -and !$script:p.HasExited){CloseOwned 7}}
if((Get-FileHash -LiteralPath $treeFixture).Hash -ne $treeFixtureHash){throw 'Source fixture changed'}
if((Get-FileHash -LiteralPath $mixedFixture).Hash -ne $mixedHash){throw 'Mixed source fixture changed'}
Write-Output "Sidebar artifacts: $out"
