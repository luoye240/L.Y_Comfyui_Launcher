# PowerShell 5.1 helper. Trust boundary: the signed-in Windows user, not
# an OS sandbox between two processes that run as that same user.
# Input/output are private anonymous pipes, never print sensitive errors.
param([Parameter(Mandatory=$true)][ValidateSet('paired','pair','publish','invoke','clear','unpair')][string]$Action)
Set-StrictMode -Version 3
[Console]::InputEncoding=[Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$VerbosePreference = 'SilentlyContinue'
$code = 'bridge_unavailable'
$got = $false
function Reply($v) { [Console]::Out.WriteLine(($v | ConvertTo-Json -Compress -Depth 4)) }
function Fail([string]$v) { $script:code=$v; throw 'bridge_operation_failed' }
function Guard($path) {
 if ([IO.File]::Exists($path) -or [IO.Directory]::Exists($path)) {
   if (([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 'bridge_unsafe_path' }
 }
}
function ProtectedWrite($obj) {
 $text=($obj | ConvertTo-Json -Compress -Depth 4)
 $buf=[Text.Encoding]::UTF8.GetBytes($text)
 try { $enc=[Security.Cryptography.ProtectedData]::Protect($buf,$entropy,[Security.Cryptography.DataProtectionScope]::CurrentUser) } finally { [Array]::Clear($buf,0,$buf.Length) }
 $tmp=[IO.Path]::Combine($dir,('tmp-'+[Guid]::NewGuid().ToString('N')))
 try {
   [IO.File]::WriteAllBytes($tmp,$enc)
   Guard $file
   if([IO.File]::Exists($file)){[IO.File]::Replace($tmp,$file,[NullString]::Value)}else{[IO.File]::Move($tmp,$file)}
 } finally { if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)} }
}
function ReadState {
 Guard $file
 if(![IO.File]::Exists($file)){return $null}
 $fi=[IO.FileInfo]::new($file)
 if($fi.Length -gt 8192){Fail 'bridge_unsafe_state'}
 $enc=[IO.File]::ReadAllBytes($file)
 $raw=[Security.Cryptography.ProtectedData]::Unprotect($enc,$entropy,[Security.Cryptography.DataProtectionScope]::CurrentUser)
 try { return ([Text.Encoding]::UTF8.GetString($raw)|ConvertFrom-Json) } finally {[Array]::Clear($raw,0,$raw.Length)}
}
function Live($s) {
 if($null -eq $s -or !$s.active){return $false}
 try{$proc=[Diagnostics.Process]::GetProcessById([int]$s.owner); return ($proc.StartTime.ToUniversalTime().Ticks.ToString() -eq $s.start -and [DateTime]::UtcNow.Ticks -lt [Int64]$s.until)}catch{return $false}
}
try {
 Add-Type -AssemblyName System.Security
 $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
 $installation=[IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('\').ToUpperInvariant()
 $hash=[Security.Cryptography.SHA256]::Create()
 try {$entropy=$hash.ComputeHash([Text.Encoding]::UTF8.GetBytes("LY.LocalBridge.v1|"+$sid.Value+"|"+$installation))}finally{$hash.Dispose()}
 $key=[BitConverter]::ToString($entropy).Replace('-','').Substring(0,32)
 $dir=[IO.Path]::Combine([Environment]::GetFolderPath('LocalApplicationData'),('LY-Workbench-Bridge-v1-'+$key))
 $file=[IO.Path]::Combine($dir,'state.dpapi')
 $mutex=[Threading.Mutex]::new($false,('Local\LY-Workbench-Bridge-'+$sid.Value+'-'+$key))
 try {$got=$mutex.WaitOne(4000)}catch [Threading.AbandonedMutexException] {$got=$true}
 if(!$got){Fail 'bridge_busy'}
 Guard $dir
 if(![IO.Directory]::Exists($dir)){
   if($Action -ne 'pair'){
    if($Action -eq 'invoke'){Fail 'bridge_not_paired'}
    Reply @{ok=$true;paired=$false};return
   }
   $acl=[Security.AccessControl.DirectorySecurity]::new()
   $acl.SetAccessRuleProtection($true,$false)
   $acl.SetOwner($sid)
   $rule=[Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow')
   $acl.AddAccessRule($rule)
   [void]([IO.DirectoryInfo]::new($dir).Create($acl))
 }
 Guard $dir
 $acl=[IO.Directory]::GetAccessControl($dir)
 if(!$acl.AreAccessRulesProtected -or $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -ne $sid.Value){Fail 'bridge_unsafe_permissions'}
 foreach($ar in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])){if($ar.IdentityReference.Value -ne $sid.Value){Fail 'bridge_unsafe_permissions'}}
 $s=ReadState
 $n=@{v=1;active=$false}
 switch($Action){
  'paired' {Reply @{ok=$true;paired=($null -ne $s)}}
  'pair' {if($null -eq $s){ProtectedWrite $n};Reply @{ok=$true;paired=$true}}
  'unpair' {if([IO.File]::Exists($file)){[IO.File]::Delete($file)};Reply @{ok=$true;paired=$false}}
  'publish' {
    if($null -eq $s){Reply @{ok=$true;paired=$false};return}
    $p=([Console]::In.ReadToEnd()|ConvertFrom-Json)
    if($p.token -cnotmatch '^[!-~]{32,256}$' -or $p.session -cnotmatch '^[0-9a-f]{32}$' -or [int]$p.port -lt 1 -or [int]$p.port -gt 65535){Fail 'bridge_invalid_state'}
    if((Live $s) -and $s.session -ne $p.session -and [int]$s.owner -ne [int]$p.owner){Fail 'bridge_other_session'}
    $pr=[Diagnostics.Process]::GetProcessById([int]$p.owner)
    ProtectedWrite @{v=1;active=$true;session=[string]$p.session;port=[int]$p.port;token=[string]$p.token;owner=[int]$p.owner;start=$pr.StartTime.ToUniversalTime().Ticks.ToString();until=[DateTime]::UtcNow.AddHours(12).Ticks.ToString()}
    Reply @{ok=$true;paired=$true}
  }
  'clear' {
    if($null -ne $s -and $s.active){$p=([Console]::In.ReadToEnd()|ConvertFrom-Json);if($p.session -ceq $s.session){ProtectedWrite $n}}
    Reply @{ok=$true;paired=($null -ne $s)}
  }
  'invoke' {
    if(![Console]::IsOutputRedirected -or ![Console]::IsInputRedirected){Fail 'bridge_private_pipe_required'}
    if($null -eq $s){Fail 'bridge_not_paired'}
    if(!(Live $s)){Fail 'bridge_offline'}
    $p=([Console]::In.ReadToEnd()|ConvertFrom-Json)
    if($p.body -isnot [string] -or [Text.Encoding]::UTF8.GetByteCount($p.body) -gt 65536){Fail 'bridge_invalid_request'}
    $envelope=($p.body | ConvertFrom-Json)
    if($envelope.action -cnotmatch '^[a-z_]{1,64}$'){Fail 'bridge_invalid_request'}
    if($envelope.action -ne 'status' -and $p.expectedSession -cne $s.session){Fail 'session_changed_check_status'}
    # The HTTP server independently rechecks the current scope. Release the
    # local state lock BEFORE network IO so a stop/unpair never waits on it.
    [void]$mutex.ReleaseMutex();$got=$false
    $url='http://127.0.0.1:'+([int]$s.port).ToString()+'/v1/control'
    $req=[Net.HttpWebRequest]::Create($url)
    $req.Method='POST';$req.ContentType='application/json; charset=utf-8';$req.Proxy=$null
    $req.AllowAutoRedirect=$false;$req.KeepAlive=$false;$req.Timeout=15000;$req.ReadWriteTimeout=15000
    $req.Headers['Authorization']='Bearer '+$s.token
    $req.Headers['X-LY-Client']=if(@('CLI','MCP','Codex','DeepSeek Harness') -ccontains $p.client){$p.client}else{'MCP'}
    $bytes=[Text.Encoding]::UTF8.GetBytes($p.body)
    $req.ContentLength=$bytes.Length
    $os=$req.GetRequestStream()
    try{$os.Write($bytes,0,$bytes.Length)}finally{$os.Dispose()}
    try{$resp=$req.GetResponse()}catch [Net.WebException]{if($null -eq $_.Exception.Response){Fail 'bridge_offline'};$resp=$_.Exception.Response}
    try {
      if($resp.ContentLength -gt 4194304){Fail 'bridge_response_too_large'}
      $buf=New-Object byte[] 8192;$stream=$resp.GetResponseStream();$mem=[IO.MemoryStream]::new()
      try {while(($n=$stream.Read($buf,0,$buf.Length)) -gt 0){
        if($mem.Length+$n -gt 4194304){Fail 'bridge_response_too_large'}
        $mem.Write($buf,0,$n)
      };$raw=[Text.Encoding]::UTF8.GetString($mem.ToArray())}finally{$stream.Dispose();$mem.Dispose()}
      Reply @{ok=$true;session=$s.session;status=[int]$resp.StatusCode;response=$raw}
    } finally {$resp.Dispose()}
  }

 }
} catch { Reply @{ok=$false;error=$code};exit 1 } finally {if($got){[void]$mutex.ReleaseMutex()};if(Get-Variable mutex -ErrorAction SilentlyContinue){$mutex.Dispose()} }

