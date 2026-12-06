import assert from 'node:assert/strict';
import { spawn, execFileSync } from 'node:child_process';
import { once } from 'node:events';
import { existsSync, mkdirSync, openSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { createServer } from 'node:http';
import { join } from 'node:path';
import WebSocket, { WebSocketServer } from 'ws';
import { setTimeout as sleep } from 'node:timers/promises';

const [root,admin,ingress,loki] = process.argv.slice(2);
const socket = join(root,'app.sock');
let count = 0;
const providerCalls=[];
const provider = createServer(async (req,res) => {
  const chunks=[];
  for await (const chunk of req) chunks.push(chunk);
  providerCalls.push(Buffer.concat(chunks).toString());
  if (req.method !== 'POST' || req.url !== '/v1/responses') { res.writeHead(404).end(); return; }
  const id = 'resp_fixture_' + (++count);
  const item = {id:'msg_fixture_'+count,type:'message',role:'assistant',status:'completed',content:[{type:'output_text',text:'Local fixture completed.',annotations:[]}]};
  const response = {id,object:'response',model:'gpt-5.2',created_at:Math.floor(Date.now()/1000),status:'completed',output:[item],usage:{input_tokens:1,output_tokens:1,total_tokens:2}};
  res.writeHead(200,{'content-type':'text/event-stream'});
  for (const event of [
    {type:'response.created',response:{...response,status:'in_progress',output:[]}},
    {type:'response.output_item.added',output_index:0,item:{...item,status:'in_progress',content:[]}},
    {type:'response.output_text.delta',item_id:item.id,output_index:0,content_index:0,delta:item.content[0].text},
    {type:'response.output_item.done',output_index:0,item},
    {type:'response.completed',response},
  ]) res.write('event: '+event.type+'\ndata: '+JSON.stringify(event)+'\n\n');
  res.end();
});
provider.listen(0,'127.0.0.1');
await once(provider,'listening');
const port = provider.address().port;
writeFileSync(join(root,'config.toml'),`model = "gpt-5.2"\nmodel_provider = "fixture"\nweb_search = "disabled"\n[model_providers.fixture]\nname = "Offline fixture"\nbase_url = "http://127.0.0.1:${port}/v1"\nwire_api = "responses"\nrequest_max_retries = 0\nstream_max_retries = 0\n`,{mode:0o600});
const log = openSync(join(root,'app.log'),'wx',0o600);
let app;
let control;
try {
  app = spawn('codex',['app-server','--listen','unix://'+socket],{cwd:root,env:{PATH:process.env.PATH,CODEX_HOME:root},stdio:['ignore',log,log]});
  const stopped = once(app,'exit');
  for(let i=0;i<100&&!existsSync(socket);i++) await sleep(50);
  control = new WebSocket('ws+unix:'+socket);
  await once(control,'open',{signal:AbortSignal.timeout(5000)});
  const pending = new Map(), events=[];
  let next=0;
  control.on('message', raw => {
    const message = JSON.parse(raw);
    if(pending.has(message.id)) {pending.get(message.id)(message);pending.delete(message.id);}
    else events.push(message);
  });
  const call = (method,params) => new Promise((ok,fail)=>{
    const id = ++next;
    const timer=setTimeout(()=>fail(Error(method+' timeout')),8000);
    pending.set(id,message=>{clearTimeout(timer); if(message.error) fail(Error(method+': '+message.error.message)); else ok(message.result);});
    control.send(JSON.stringify({id,method,params}));
  });
  await call('initialize',{clientInfo:{name:'plow-dispatch-fixture',version:'1'}});
  control.send(JSON.stringify({method:'initialized'}));
  const targets = [];
  for (const [repository, socketName] of [["fixture/one","relay.sock"],["fixture/two","drop.sock"]]) {
    const {thread} = await call('thread/start',{cwd:root});
    targets.push({repository,enabledAtMs:Date.now()-4000,codex:{socket:"/proof/"+socketName,scope:"fixture-native",sessionId:thread.id}});
  }
  writeFileSync(join(root,'target.json'),JSON.stringify(targets),{mode:0o600});

  let dropped=0;
  const transports=[];
  for(const [name,drop] of [["relay.sock",false],["drop.sock",true]]) {
    const http = createServer();
    const relay = new WebSocketServer({server:http});
    const connected = new Set();
    transports.push({relay,http,connected});
    http.listen(join(root,name));
    await once(http,'listening');
    relay.on('connection',client=>{
      const backend=new WebSocket('ws+unix:'+socket);
      connected.add(backend);
      backend.on('close',()=>connected.delete(backend));
      backend.on('error',()=>client.terminate());
      backend.on('message', data=> { if (client.readyState===WebSocket.OPEN) client.send(data.toString()); });
      client.on('message', async data=>{
        if (backend.readyState!==WebSocket.OPEN) await once(backend,'open');
        const message=JSON.parse(data.toString());
        if(drop&&message.method==='turn/start') {
          backend.send(data.toString(), ()=>{ dropped++; client.terminate(); });
        } else backend.send(data.toString());
      });
    });
  }

  const request = async (url,body) => {
    const response=await fetch(url,{method:'POST',headers:{'content-type':'application/json'},
      ...(body===undefined?{}:{body:JSON.stringify(body)}),signal:AbortSignal.timeout(6000)});
    const result=await response.text();
    assert(response.ok,`${new URL(url).pathname} ${response.status}: ${result}`);
    return result ? JSON.parse(result) : null;
  };
  const until=async (poll, name, tries=350)=>{
    for(let i=0;i<tries;i++) {const result=await poll(); if(result)return result; await sleep(350);}
    throw Error('Missing '+name);
  };
  try {
    await request(admin+'/deployments',{uri:'http://worker:9086'});
    const batches=[];
    for(const entry of targets) {
      const numbers=['1','2','3','4','5'];
      const cutoff=Date.now()-10;
      const batchId=createHash('sha256').update(JSON.stringify([entry.repository,entry.enabledAtMs,numbers])).digest('hex');
      const scope={repository:entry.repository,enabledAtMs:entry.enabledAtMs,start:entry.enabledAtMs-1,cutoff,
        samples:numbers.map((prNumber,index)=>({repository:entry.repository,prNumber,mergedMs:entry.enabledAtMs+100+index})),
        scores:[{repository:entry.repository,preceding:'50',plantBps:4900,qualityBps:7501}],scoreCovered:true,destination:'codex'};
      const url=ingress+'/PlowMergeTrigger/'+encodeURIComponent(`${entry.repository}:${entry.enabledAtMs}`)+'/observe';
      await request(url,scope);
      await request(url,scope);
      batches.push({ url, scope, batchId, numbers });
    }
    await until(()=>count===2&&dropped===1,'two distinct provider requests and the deliberately lost response');
    await until(()=>events.some(e=>e.method==='turn/completed'), 'first native terminal notification');
    await sleep(250);
    const spool=join(root,'spool');
    execFileSync(process.execPath,['extract/harness/codex/read.ts','backfill','--once'],{stdio:'inherit',timeout:85000,
      env:{...process.env,PLOW_CAPTURE_SCOPE:'fixture-native',PLOW_CODEX_ROOTS:join(root,'sessions'),PLOW_CAPTURE_STATE:join(root,'capture'),PLOW_CAPTURE_SPOOL:spool}});
    const lines=readdirSync(join(spool,'codex')).flatMap(name=>readFileSync(join(spool,'codex',name),'utf8').trim().split('\n'));
    const values=lines.filter(line=>/^codex_(turn|merge_submission)$/.test(JSON.parse(line).kind))
      .map(line=>[`${JSON.parse(line).timestampMs}000000`,line]).sort((a,b)=>a[0].localeCompare(b[0]));
    assert.equal(values.filter(([,line])=>JSON.parse(line).kind==='codex_merge_submission').length,2);
    const pushed=await fetch(loki+'/loki/api/v1/push',{method:'POST',headers:{'x-scope-orgid':'native-trigger-fixture','content-type':'application/json'},
      body:JSON.stringify({streams:[{stream:{plow_source:'codex_history'},values}]})});
    assert.equal(pushed.status,204,await pushed.text());
    for(const batch of batches) {
      const exact=ingress+`/PlowMergeBatch/${batch.batchId}/receipt`;
      const receipt=await until(()=>request(exact),'durable completed batch receipt');
      assert.equal(receipt.status,'completed');
      const source=values.map(([,line])=>JSON.parse(line)).find(r=>r.batchId===batch.batchId);
      assert.equal(receipt.turnId,source.turnId);
      assert.equal(receipt.submissionEventId,source.eventId);
      await request(batch.url, batch.scope);
      await request(ingress + `/PlowMergeBatch/${batch.batchId}/deliver`, {
        repository: batch.scope.repository, enabledAtMs: batch.scope.enabledAtMs,
        pullRequests: batch.numbers, sendBeforeMs: Date.now() + 86_400_000, passedPlantGate: true, destination: "codex",
      });
      assert.deepEqual(await request(exact), receipt);
      console.log(`${batch.scope.repository} completed as its exact native turn`);
    }
    const legacy = batches[0];
    const legacyId = createHash('sha256').update('retained-legacy-fixture').digest('hex');
    await assert.rejects(() => request(ingress + `/PlowMergeBatch/${legacyId}/deliver`, {
      repository: legacy.scope.repository, enabledAtMs: legacy.scope.enabledAtMs,
      pullRequests: legacy.numbers, sendBeforeMs: Date.now() - 1, passedPlantGate: true,
    }), /T3 webhook delivery window expired/);
    assert.equal(count,2);
    assert.equal(providerCalls.filter(body=>body.includes("Run $plow for fixture/one")).length,1);
    assert.equal(providerCalls.filter(body=>body.includes("Run $plow for fixture/two")).length,1);
    assert(!(readdirSync(join(root,'state')).some(name=>name.endsWith('.thread'))));
    console.log('Both repository batches completed exactly once, including the lost App Server response.');
  } finally {
    for(const {relay,http,connected} of transports) {
      for(const peer of relay.clients) peer.terminate();
      for(const peer of connected) peer.terminate();
      relay.close(); http.close();
    }
  }
  control.terminate();
  app.kill();
  await stopped;
} finally { control?.terminate();app?.kill();provider.close(); }
