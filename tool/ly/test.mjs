import {test} from 'node:test';
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {createHash,randomBytes} from 'node:crypto';
import {once} from 'node:events';
import {createInterface} from 'node:readline';
import {fileURLToPath} from 'node:url';
import {parse,call,rpc,matchStyle,styleCandidates,controlError} from './ly.mjs';

test('style session: fixed seed, review gate, pause and autonomous matching',{timeout:20000},async t=>{
  const token=randomBytes(32).toString('hex');
  const child=spawn(process.env.DART_BIN??'dart',['--packages=.dart_tool/package_config.json','tool/ly/fixture.dart'],{
    cwd:fileURLToPath(new URL('../../',import.meta.url)),env:{...process.env,TEST_STYLE:'1',TEST_LORAS:'1',TEST_DIGEST:createHash('sha256').update(token).digest('hex')},stdio:['pipe','pipe','inherit']});
  t.after(()=>child.stdin.end('stop\n'));
  const input=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  process.env.LY_PORT=(await input.next()).value;
  process.env.LY_TOKEN=token;
  const start={goal:'ink wash',seed:42,limit:3};
  await assert.rejects(call('style_start',{...start,limit:4}),/invalid_experiment/);
  await call('style_start',start);
  const args=parse(['style','step','--prompt','test','--lora','ink:0.4','--request-id','inktrial01']).args;
  await assert.rejects(call('generate',args),/style_step_required/);
  await assert.rejects(call('style_step',{...args,seed:43}),/seed_locked/);
  const {job}=await call('style_step',args);
  assert.equal((await call('style_step',args)).job,job);
  await assert.rejects(call('style_step',{...args,request_id:'inktrial02'}),/review_required/);
  await assert.rejects(call('style_review',{job,score:60,note:'test'}),/preview_required/);
  await call('style_pause',{});
  await assert.rejects(call('style_preview',{job}),/paused/);
  await call('style_resume',{});
  const out=await rpc({id:9,jsonrpc:'2.0',method:'tools/call',params:{name:'ly_style_preview',arguments:{job}}});
  assert.equal(out.result.content[0].type,'image');
  const state=await matchStyle({start,pollMs:10,
    plan:async({best})=>{
      assert.equal(best.job,job);
      return {prompt:'ink wash',loras:[{name:'ink',model:.65}]};
    },
    evaluate:async({candidate,image})=>{
      assert.equal(candidate.settings.seed,42);
      assert.equal(image.mime,'image/jpeg');
      return {score:candidate.job===job?60:94,note:'synthetic'};
    }});
  assert.equal(state.state,'matched');
  assert.equal(state.rounds.length,2);
  assert.equal(state.best,state.rounds[1].job);
  await assert.rejects(call('style_step',args),/experiment_finished/);
  assert.equal((await call('status',{})).remaining,1);
});

test('candidate research respects missing profiles and reuses cached evidence',async()=>{
  const calls=[];
  const invoke=async(action,{name})=>{
    if(action==='loras')return {loras:['cached','private','new','unknown'].map(name=>({name,sha256:name==='unknown'?null:'a'.repeat(64)}))};
    if(name==='private')throw Error('not_shared');
    if(action==='research')calls.push(name);
    return name==='cached'||action==='research'?{public:{title:name}}:{};
  };
  const rows=await styleCandidates('ink',{research:true,invoke});
  assert.deepEqual(calls,['new']);
  assert.equal(rows[1].profile,null);
  assert.equal(rows[2].profile.public.title,'new');
  assert.equal(rows.length,4);
});

test('CLI parsing and MCP schema agree',async()=>{
  assert.deepEqual(parse(['lora','search','soft ink','--json']),{action:'loras',args:{query:'soft ink'}});
  assert.equal(parse(['workflows','inspect','wf']).args.id,'wf');
  assert.equal(parse(['lora','combinations','list']).action,'combinations');
  assert.equal(parse(['jobs','result','id']).args.job,'id');
  assert.throws(()=>parse(['generate','--cfg','4','--cfg','8']));
  assert.throws(()=>parse(['generate','--image','forbidden']));
  const scoped=parse(['generate','--prompt','fixture','--lora-mode','replace','--reference-ids','{"reference:691:001":"r_a1b2c3d4"}']);
  assert.equal(scoped.args.lora_mode,'replace');
  assert.deepEqual(scoped.args.reference_ids,{'reference:691:001':'r_a1b2c3d4'});
  assert.equal(scoped.args.workflow_mode,undefined);
  assert.equal(parse(['generate','--workflow-mode','image']).args.workflow_mode,'image');
  assert.equal(parse(['style','step','--workflow-mode','text']).args.workflow_mode,'text');
  assert.throws(()=>parse(['generate','--workflow-mode','mixed']),/invalid_argument/);
  await assert.rejects(call('generate',{prompt:'x',request_id:'abcdefgh',workflow_mode:'mixed'}),/invalid_argument/);
  await assert.rejects(call('generate',{prompt:'x',request_id:'abcdefgh',lora_mode:'edit_file'}),/invalid_argument/);
  for(const bad of ['C:/secret.png','https://example.invalid/image','data:image/png;base64,X']){
    await assert.rejects(call('generate',{prompt:'x',request_id:'abcdefgh',reference_ids:{slot:bad}}),/invalid_argument/);
  }
  await assert.rejects(call('generate',{prompt:'x',request_id:'abcdefgh',reference_ids:Object.fromEntries(Array.from({length:9},(_,i)=>['slot'+i,'r_'+i]))}),/too_many_references/);
  await assert.rejects(call('generate',{prompt:'x',request_id:'abcdefgh',seed:1.5}),/invalid_argument/);
  const bad=controlError({error:'permission_denied',detail:{node:'C:/secret',index:1.4,credentials:'never'}});
  assert.equal(bad.message,'permission_denied');
  assert.equal(bad.detail,undefined);
  assert.deepEqual(controlError({error:'not_allowed',detail:{node:'layer:1',index:0,secret:'never'}}).detail,{node:'layer:1',index:0});
  const result=await rpc({id:1,jsonrpc:'2.0',method:'tools/list'});
  assert.equal(result.result.tools.length,21);
  for(const name of ['ly_generate','ly_style_step']){
    const props=result.result.tools.find(x=>x.name===name).inputSchema.properties;
    assert.deepEqual(props.lora_mode.enum,['append','replace','disable_embedded']);
    assert.equal(props.reference_ids.maxProperties,8);
    assert.equal(props.reference_ids.additionalProperties.type,'string');
    assert.deepEqual(props.workflow_mode.enum,['text','image']);
    assert.equal(result.result.tools.find(x=>x.name===name).inputSchema.required.includes('workflow_mode'),false);
  }
  assert.equal(parse(['lora','research','ink']).action,'research');
  assert.equal(parse(['lora','knowledge','ink']).action,'knowledge');
  assert.equal(parse(['lora','knowledge','update','ink','--summary','draft']).args.summary,'draft');
  assert.equal(await rpc({jsonrpc:'2.0',method:'notifications/initialized'}),undefined);
  assert.equal((await rpc({id:2,jsonrpc:'2.0',method:'tools/call',params:{name:'read_file'}})).error.code,-32602);
});

test('Dart loopback gateway, CLI and MCP over stdio', {timeout:30000}, async t=>{
  const token=randomBytes(32).toString('hex');
  const cwd=fileURLToPath(new URL('../../',import.meta.url));
  const fixture=spawn(process.env.DART_BIN??'dart',['--packages=.dart_tool/package_config.json','tool/ly/fixture.dart'],{
    cwd,env:{...process.env,TEST_LORAS:'1',TEST_DIGEST:createHash('sha256').update(token).digest('hex')},stdio:['pipe','pipe','inherit']});
  t.after(()=>{fixture.stdin.end('stop\n');});
  const input=createInterface({input:fixture.stdout})[Symbol.asyncIterator]();
  const port=(await input.next()).value;
  assert.match(port,/^\d+$/);
  process.env.LY_PORT=port;
  process.env.LY_TOKEN='a'.repeat(64);
  await assert.rejects(call('status',{}),/forbidden/);
  process.env.LY_TOKEN=token;
  const client=(...args)=>spawn(process.execPath,['tool/ly/ly.mjs',...args],{cwd,stdio:['pipe','pipe','inherit']});
  const cli=client('status','--json');
  const [line]=await once(cli.stdout,'data');
  assert.equal(JSON.parse(line).data.remaining,3);
  const mcp=client('mcp');
  t.after(()=>mcp.stdin.end());
  const reader=createInterface({input:mcp.stdout})[Symbol.asyncIterator]();
  let id=0;
  async function send(method,params){
    mcp.stdin.write(JSON.stringify({jsonrpc:'2.0',id:++id,method,params})+'\n');
    const reply=JSON.parse((await reader.next()).value);
    assert.equal(reply.id,id);
    return reply.result;
  }
  assert.equal((await send('initialize',{protocolVersion:'2025-06-18',clientInfo:{name:'codex-cli'}})).protocolVersion,'2025-06-18');
  assert.equal((await send('tools/list')).tools.length,21);
  for(const action of ['knowledge','research','annotate']){
    await assert.rejects(call(action,{name:'ink',...(action==='annotate'?{summary:'draft'}:{})}),/permission_denied/);
  }
  await assert.rejects(call('models',{}),/permission_denied/);
  await assert.rejects(call('combinations',{}),/permission_denied/);
  assert.equal((await call('loras',{})).action,'loras');
  const a=parse(['generate','--prompt','fixture','--lora','ink:0.5:0.7','--seed','43','--request-id','fixture1']).args;
  await assert.rejects(call('generate',{...a,prompt:'invalid'}),/invalid_prompt/);
  await assert.rejects(call('generate',{...a,prompt:'blocked embedded LoRA'}),e=>{
    assert.equal(e.message,'embedded_lora_not_authorized');
    assert.deepEqual(e.detail,{node:'943',index:0});
    return true;
  });
  const cliError=client('generate','--prompt','blocked embedded LoRA','--request-id','blocked_cli_1');
  const [cliLine]=await once(cliError.stdout,'data');
  assert.deepEqual(JSON.parse(cliLine),{ok:false,request_id:'blocked_cli_1',
    error:'embedded_lora_not_authorized',detail:{node:'943',index:0}});
  const mcpError=await send('tools/call',{name:'ly_generate',arguments:{...a,prompt:'blocked embedded LoRA'}});
  assert.equal(mcpError.isError,true);
  assert.equal(mcpError.content[0].text,'embedded_lora_not_authorized (#943, entry 0)');
  const first=await call('generate',a);
  const retry=await send('tools/call',{name:'ly_generate',arguments:Object.fromEntries(Object.entries(a).reverse())});
  assert.equal(JSON.parse(retry.content[0].text).job,first.job);
  assert.equal((await call('status',{})).starts,1);
  await assert.rejects(call('generate',{...a,seed:12}),/conflict/);
  const second=await call('generate',{...a,seed:44,request_id:'fixture2'});
  const result=await call('jobs_result',{job:first.job});
  assert.equal(result.status,'completed');
  assert.equal(result.settings.loras[0].clip,.7);
  assert.equal(result.path,undefined);
  await assert.rejects(call('jobs_result',{job:'desktop'}),/unknown_job/);
  assert.deepEqual((await call('compare',{a:first.job,b:second.job,diff_only:true})).rows,[{field:'seed',a:43,b:44}]);
  const held=await call('generate',{...a,prompt:'hold',request_id:'fixture3'});
  await call('jobs_cancel',{job:held.job});
  assert.equal((await call('jobs_status',{job:held.job})).status,'cancelled');
  await assert.rejects(call('generate',{...a,request_id:'fixture4'}),/budget/);
  const final=await call('status',{});
  assert.equal(final.remaining,0);
  assert.ok(final.audit.some(([client,action])=>client==='CLI'&&action==='status'));
  assert.ok(final.audit.some(([client,action])=>client==='Codex'&&action==='generate'));
  assert.ok(final.audit.some(([,action,outcome])=>action==='models'&&outcome==='permission_denied'));
  assert.ok(!JSON.stringify(final.audit).includes('fixture'));
  assert.ok(!JSON.stringify(final.audit).includes(token));
});

test('stop revokes the session and requests cancellation only for outstanding jobs',{timeout:15000},async t=>{
  const token=randomBytes(32).toString('hex');
  const child=spawn(process.env.DART_BIN??'dart',['--packages=.dart_tool/package_config.json','tool/ly/fixture.dart'],{
    cwd:fileURLToPath(new URL('../../',import.meta.url)),
    env:{...process.env,TEST_DIGEST:createHash('sha256').update(token).digest('hex')},stdio:['pipe','pipe','inherit']});
  t.after(()=>child.stdin.end());
  const reader=createInterface({input:child.stdout})[Symbol.asyncIterator]();
  process.env.LY_PORT=(await reader.next()).value;
  process.env.LY_TOKEN=token;
  await assert.rejects(call('style_status',{}),/permission_denied/);
  await assert.rejects(call('loras',{}),/permission_denied/);
  await assert.rejects(call('generate',{prompt:'no LoRA permission',request_id:'denied-1',loras:[{name:'ink'}]}),/permission_denied/);
  assert.equal((await call('status',{})).remaining,3);
  const completed=await call('generate',{prompt:'finished',request_id:'finished-1'});
  assert.equal((await call('jobs_status',{job:completed.job})).status,'completed');
  const active=await call('generate',{prompt:'hold',request_id:'still-running'});
  assert.equal(active.status,'running');
  child.stdin.end('stop\n');
  assert.deepEqual(JSON.parse((await reader.next()).value),{cancelled:1,error:'closed'});
  await assert.rejects(call('status',{}),/workbench_unavailable/);
});
