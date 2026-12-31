// Offline, isolated, synthetic status only. Requires a local DSH install.
// Run: node tool/ly/bridge-test.mjs "D:\Program Files\deepseek_harness"
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {createHash,randomBytes,randomUUID} from 'node:crypto';
import {mkdtemp,copyFile,unlink,rmdir,readdir} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join,dirname} from 'node:path';
import {fileURLToPath,pathToFileURL} from 'node:url';
import {pairAction} from './ly-paired.mjs';
const target=process.argv[2];
if(!target||process.platform!=='win32')throw Error('Windows DSH installation directory required');
const sdk=join(target,'resources','app','dsh','node_modules','@modelcontextprotocol','client','dist');
const {Client}=await import(pathToFileURL(join(sdk,'index.mjs')));
const {StdioClientTransport}=await import(pathToFileURL(join(sdk,'stdio.mjs')));
const tmp=await mkdtemp(join(tmpdir(),'ly-bridge-test-'));
const here=dirname(fileURLToPath(import.meta.url));
const files=['ly.mjs','ly-paired.mjs','ly-pair.ps1'];
const endpoint=async value=>{
  const token=randomBytes(32).toString('hex'),session=randomUUID().replaceAll('-','');
  const http=createServer(async(req,res)=>{
    const parts=[];for await(const part of req)parts.push(part);
    const {action,args}=JSON.parse(Buffer.concat(parts));
    const good=req.url==='/v1/control' && req.headers.authorization==='Bearer '+token;
    res.writeHead(good?(value==='A'&&action==='models'?400:200):403,{'Content-Type':'application/json'});
    if(good&&value==='A'&&action==='models'){
      res.end(JSON.stringify({ok:false,error:'embedded_lora_not_authorized',detail:{node:'943',index:0,secret:'omitted'}}));
      return;
    }
    // Echo only this phase's wire fields, never a real model/generation call.
    const echoMode=value==='A'&&['generate','style_step'].includes(action)
      ? {mode:args.workflow_mode??null,reference_ids:args.reference_ids??null} : {};
    res.end(JSON.stringify(good?{ok:true,data:{fixture:value,action,remaining:0,...echoMode}}:{ok:false,error:'unauthorized'}));
  });await new Promise(resolve=>http.listen(0,'127.0.0.1',resolve));
  return {http,creds:{port:http.address().port,token,owner:process.pid,session}};
};
let client,transport,a,b,dart;
const helper=join(tmp,'ly-pair.ps1');
const op=(k,v)=>pairAction(k,v,helper);
try{
 for(const f of files)await copyFile(join(here,f),join(tmp,f));
const base=join(target,'resources','app','dsh','node_modules','@deepseek-ai');
const {Context}=await import(pathToFileURL(join(base,'cordis','lib','index.js')));
const {McpClientHost}=await import(pathToFileURL(join(base,'dsh-mcp-client','lib','index.js')));
const host=new McpClientHost(new Context());
const spec=host.validate({serverName:'ly',transport:'stdio',command:process.execPath,args:[join(tmp,'ly.mjs'),'mcp','--paired']},['ly']);
const probe=await host.probe(spec,{timeoutMs:12000,maxToolNames:100});
assert.equal(probe.ok,true);
assert.equal(probe.serverInfo.name,'ly-workbench');
assert(probe.toolNames.includes('ly_status'));

 assert.equal((await op('paired')).paired,false);
 await op('pair');
 a=await endpoint('A');await op('publish',a.creds);
 client=new Client({name:'dsh-mcp-client',version:'0.0.1'},{
   capabilities:{},versionNegotiation:{mode:'auto'}
 });
 transport=new StdioClientTransport({command:process.execPath,args:[join(tmp,'ly.mjs'),'mcp','--paired'],env:{SystemRoot:process.env.SystemRoot},cwd:tmp,stderr:'ignore'});
 await client.connect(transport);
 const pid=transport.pid;
 const {tools}=await client.listTools();
 assert(tools.some(x=>x.name==='ly_status'));
 const run=async(name,args={})=>client.callTool({name,arguments:args});
 const fixture=async()=>JSON.parse((await run('ly_status')).content[0].text).fixture;
 assert.equal(await fixture(),'A');
 for(const name of ['ly_generate','ly_style_step']){
   const tool=tools.find(t=>t.name===name);
   assert.deepEqual(tool.inputSchema.properties.workflow_mode.enum,['text','image']);
   assert.equal(tool.inputSchema.required.includes('workflow_mode'),false);
   const common={prompt:'transport-only synthetic data',request_id:'phase10_echo_modes'};
   const image=await run(name,{...common,workflow_mode:'image',reference_ids:{'reference:1:001':'r_synthetic'}});
   const data=JSON.parse(image.content[0].text);
   assert.equal(data.mode,'image');
   assert.deepEqual(data.reference_ids,{'reference:1:001':'r_synthetic'});
   const legacy=await run(name,common);
   assert.equal(JSON.parse(legacy.content[0].text).mode,null);
   const badMode=await run(name,{...common,workflow_mode:'mixed'});
   assert.equal(badMode.isError,true);
   assert.match(badMode.content[0].text,/invalid_argument/);
 }
 const pairedError=await run('ly_models');
 assert.equal(pairedError.isError,true);
 assert.equal(pairedError.content[0].text,'embedded_lora_not_authorized (#943, entry 0)');
 await op('clear',{session:a.creds.session});
 assert.match((await run('ly_status')).content[0].text,/bridge_offline/);
 b=await endpoint('B');await op('publish',b.creds);
 assert.match((await run('ly_models')).content[0].text,/session_changed_check_status/);
 assert.equal(await fixture(),'B');
 assert.equal(JSON.parse((await run('ly_models')).content[0].text).fixture,'B');
 assert.equal(transport.pid,pid);
 await op('clear',{session:b.creds.session});
 if(process.env.DART_BIN){
   const creds={token:randomBytes(32).toString('hex'),session:randomUUID().replaceAll('-','')};
   dart=spawn(process.env.DART_BIN,['--packages=.dart_tool/package_config.json','tool/ly/fixture.dart'],{
     cwd:join(here,'..','..'),env:{...process.env,TEST_DSH_SCOPE:'1',TEST_DIGEST:createHash('sha256').update(creds.token).digest('hex')},
     stdio:['pipe','pipe','inherit'],windowsHide:true});
   dart.once('error',()=>{});
   const events=createInterface({input:dart.stdout})[Symbol.asyncIterator]();
   const endpoint=(await events.next()).value;
   assert.match(endpoint,/^\d+$/);
   await op('publish',{...creds,port:Number(endpoint),owner:process.pid});
   const payload=async name=>JSON.parse((await run(name)).content[0].text);
   assert.equal((await payload('ly_status')).scope_revision,1);
   assert.equal((await payload('ly_models')).action,'models');
   dart.stdin.write('revoke-models\n');
   assert.equal((await events.next()).value,'2');
   assert.match((await run('ly_models')).content[0].text,/permission_denied/);
   const status=await payload('ly_status');
   assert.equal(status.scope_revision,2);
   assert.equal(status.remaining,3);
   assert.equal(status.starts,0);
   dart.stdin.write('grant-models\n');
   assert.equal((await events.next()).value,'3');
   assert.equal((await payload('ly_models')).action,'models');
   assert.equal(transport.pid,pid);
   await op('clear',{session:creds.session});
   console.log('PASS: real Dart server live revocation/restore on same DSH MCP, revisions 1-3, zero generation.');
 }
 await op('unpair');
 assert.match((await run('ly_status')).content[0].text,/bridge_not_paired/);
 console.log('PASS: DSH-bundled MCP client, one stdio process, tool discovery, A -> offline -> B, status gate, revocation. No model or generation.');
}finally{
 if(client)await client.close().catch(()=>{});
 if(dart?.pid && dart.exitCode===null){const closed=once(dart,'exit');dart.stdin.end('stop\n');await closed;}
 for(const ep of [a,b])if(ep)await new Promise(r=>ep.http.close(r));
 await op('unpair').catch(()=>{});
 for(const f of files)await unlink(join(tmp,f)).catch(()=>{});
 await rmdir(tmp).catch(()=>{});
}

