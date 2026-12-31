// Explicit --paired mode; NEVER fall back to LY_TOKEN if this mode is selected.
import {spawn} from 'node:child_process';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
export const pairHelper=fileURLToPath(new URL('./ly-pair.ps1',import.meta.url));
export async function pairAction(action, input, helper=pairHelper) {
  if(process.platform!=='win32')throw Error('bridge_windows_only');
  return new Promise((resolve,reject)=>{
    const pwsh=join(process.env.SystemRoot??'C:\\Windows','System32','WindowsPowerShell','v1.0','powershell.exe');
    const proc=spawn(pwsh,['-NoLogo','-NoProfile','-NonInteractive','-File',helper,action],
      {windowsHide:true,shell:false,stdio:['pipe','pipe','ignore']});
    let output='',tooLarge=false;
    const timer=setTimeout(()=>proc.kill(),25000);
    const stop=()=>{clearTimeout(timer);reject(Error('bridge_unavailable'));};
    proc.once('error',stop);
    proc.stdin.on('error',()=>{});
    proc.stdout.setEncoding('utf8');
    proc.stdout.on('data',s=>{output+=s;if(output.length>(action==='invoke'?12*1024*1024:4096)){tooLarge=true;proc.kill();}});
    proc.once('close',code=>{
      clearTimeout(timer);
      try {
        if(tooLarge)throw Error();
        const data=JSON.parse(output.trim().replace(/^\uFEFF/,''));
        if(code!==0||data.ok!==true){
          reject(Error(['bridge_not_paired','bridge_offline','bridge_busy','bridge_other_session','bridge_unsafe_permissions','bridge_unsafe_path','bridge_invalid_request','session_changed_check_status','bridge_response_too_large'].includes(data.error)?data.error:'bridge_unavailable'));
          return;
        }
        resolve(data);
      }catch{stop();}
    });
    proc.stdin.end(input===undefined?'':JSON.stringify(input));
  });
}
export function pairedInvoker(run=(payload)=>pairAction('invoke',payload),makeError=(result)=>Error(/^[a-z_]{1,80}$/.test(result?.error)?result.error:'rejected')){
  let checked=null;
  return async(action,body,client='MCP')=>{
    let data;
    try{data=await run({body,client,expectedSession:checked});}catch(err){checked=null;throw err;}
    if(!/^[0-9a-f]{32}$/.test(data.session??'')||typeof data.response!=='string'||!Number.isInteger(data.status))throw Error('bridge_invalid_state');
    let result;
    try{result=JSON.parse(data.response);}catch{throw Error('bridge_invalid_response');}
    if(data.status!==200||result?.ok!==true)throw makeError(result);
    if(action==='status')checked=data.session;
    return result.data;
  };
}

