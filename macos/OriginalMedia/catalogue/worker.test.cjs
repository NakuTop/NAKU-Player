const { test } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { Miniflare, Response } = require('miniflare');

async function fixture(t, body, limit=60) {
  const calls = [];
  const env = new Miniflare({
    modules: true,
    scriptPath: path.join(__dirname, 'worker.mjs'),
    compatibilityDate: '2026-04-01',
    host: '127.0.0.1', port: 0,
    ratelimits: { LIMITER: {namespace_id:'7103', simple:{limit,period:60}} },
    outboundService: async req => {
      calls.push(req);
      const status = typeof body === 'number' ? body : 200;
      return new Response(status === 200 ? body : 'Unavailable', {
        status, headers:{'content-type':'text/html; charset=utf-8'}
      });
    }
  });
  t.after(()=>env.dispose());
  const send = (value,endpoint='/v1/catalogue') => env.dispatchFetch('https://example.test'+endpoint,{
    method:'POST', headers:{'Content-Type':'application/json','Cookie':'local=secret','Authorization':'no-forward'},
    body:JSON.stringify(value)
  });
  return {calls,send,env};
}

const messages = [
  ['名称：青石 1998','https://pan.quark.cn/s/q12345'],
  ['片名：青石 1998','https://pan.quark.cn.evil.test/s/other1'],
  ['其他电影','https://pan.quark.cn/s/other2'],
  ['青石 提取码 abcd','https://pan.quark.cn/s/other3'],
  ['青石','https://pan.quark.cn/s/other4?pwd=abcd'],
  ['其他电影<br/>简介：青石 1998','https://pan.quark.cn/s/other5']
].map(([name,link],index)=>`<div class="tgme_widget_message" data-post="movie/${index}">
  <div class="tgme_widget_message_text"><b>${name}</b><br/><a href="${link}">分享</a></div>
</div>`).join('');

test('only title and public IDs, no copied client headers or other posts', async t => {
  const {calls,send,env} = await fixture(t,messages);
  const request = {names:['青石','Blue Stone','青石 1998']};
  const r = await send(request);
  assert.equal(r.status,200);
  assert.deepEqual(await r.json(),{hits:[{title:'青石 1998',id:'q12345'}]});
  assert.equal(calls.length,26);
  for(const req of calls){
    const url = new URL(req.url);
    assert.equal(url.origin,'https://t.me');
    assert.match(url.pathname,/^\/s\/\w+$/);
    assert.deepEqual([...url.searchParams.keys()],['q']);
    assert.equal(req.method,'GET');
    assert.ok(request.names.includes(url.searchParams.get('q')));
    assert.equal(req.headers.get('cookie'),null);
    assert.equal(req.headers.get('authorization'),null);
  }
  const cache = (await env.getCaches()).default;
  const hash = require('node:crypto').createHash('sha256')
    .update(JSON.stringify(request.names)).digest('hex');
  const cached = 'https://example.test/catalogue-v1/'+hash;
  for(let i=0;i<50 && !(await cache.match(cached));i++) {
    await new Promise(resolve=>setTimeout(resolve,10));
  }
  assert.ok(await cache.match(cached));
  const second = await send(request);
  assert.equal(second.status,200);
  assert.equal(calls.length,26);
});
test('reject arbitrary URLs, unknown parameters, oversized requests and mixed inputs', async t=>{
  const {send,calls} = await fixture(t,messages);
  for (const data of [{names:['https://invalid.example']},{names:['青石'],url:'https://invalid.example'},
      {names:['青石','青石']},{names:['a','b']},{names:[]},{names:[1]},{names:['青石\n非法']}]) {
    assert.equal((await send(data)).status,400);
  }
  assert.equal((await send({names:['a'.repeat(1200)]})).status,413);
  assert.equal((await send({names:['青石']},'/v1/other')).status,404);
  assert.equal(calls.length,0);
});
test('failures stay retryable, rate limit avoids upstream requests', async t=>{
  const {send,calls} = await fixture(t,403,2);
  const query = {names:['青石']};
  assert.equal((await send(query)).status,503);
  assert.equal((await send(query)).status,503);
  assert.equal((await send(query)).status,429);
  assert.equal(calls.length,32);
});
test('stream emits only public rows and a warm request gets the full list',async t=>{
  const {env,calls}=await fixture(t,messages);
  const url='https://example.test/v1/catalogue';
  const send=()=>env.dispatchFetch(url,{method:'POST',headers:{'Content-Type':'application/json','Accept':'application/x-ndjson'},body:JSON.stringify({names:['青石']})});
  const res=await send();
  assert.equal(res.headers.get("content-type"),'application/x-ndjson');
  const hits=(await res.text()).trim().split('\n').flatMap(line=>JSON.parse(line).hits);
  assert.ok(hits.length);
  for(const row of hits) assert.deepEqual(Object.keys(row).sort(),['id','title']);
  assert.equal(hits.length,new Set(hits.map(x=>x.id+'/'+x.title)).size);
  await new Promise(r=>setTimeout(r,100));
  assert.deepEqual((await (await send()).json()).hits,hits);
  assert.equal(calls.length,16);
});
test('readiness sends only a fixed probe, never includes results or user terms',async t=>{
  const {env,calls}=await fixture(t,messages.replaceAll('青石','4K'));
  const r=await env.dispatchFetch('https://example.test/');
  assert.equal(r.status,200);
  assert.equal(await r.text(),'');
  assert.equal(calls.length,2);
  assert.ok(calls.every(req=>new URL(req.url).searchParams.get("q")==="4K"));
  const bad=await env.dispatchFetch('https://example.test/?q=other');
  assert.equal(bad.status,404);
});
test('mentions buried in plot text are not titles and numbered rows are cleaned', async t=>{
  const post = (title,id)=>`<div class="tgme_widget_message" data-post="movie/${id}"><div class="tgme_widget_message_text">${title}<br><a href="https://pan.quark.cn/s/${id}">分享</a></div></div>`;
  const {send}=await fixture(t,post('故事背景设定在一个名叫蓝海的世界','junk123')+
    post('今年秋天一位年轻的船长来到遥远的海岸寻找蓝海，遇上新的朋友。','junk234')+
    post('8.&nbsp;蓝海','good123'));
  const r=await send({names:['蓝海']});
  assert.equal(r.status,200);
  assert.deepEqual((await r.json()).hits,[{title:'8. 蓝海',id:'good123'}]);
});
test('a partial batch refreshes before a full batch and never hides valid rows', async t=>{
  const {env,send,calls}=await fixture(t,messages);
  const names=['青石'];
  const cache=(await env.getCaches()).default;
  const hash=require('node:crypto').createHash('sha256').update(JSON.stringify(names)).digest('hex');
  const cached='https://example.test/catalogue-v1/'+hash;
  const prior=[{title:'青石',id:'old123'}];
  await cache.put(cached,Response.json({hits:prior},{headers:{
    'Cache-Control':'public, max-age=21600','X-Coverage':'partial','X-Checked-At':String(Date.now()-90000)}}));
  assert.deepEqual((await (await send({names})).json()).hits,prior);
  for(let i=0;i<80 && (await cache.match(cached))?.headers.get('X-Coverage')!=='complete';i++){
    await new Promise(resolve=>setTimeout(resolve,10));
  }
  assert.equal(calls.length,16);
  assert.deepEqual((await (await send({names})).json()).hits,[{title:'青石 1998',id:'q12345'}]);
});

test('Pages binds a fixed service and strips browser sessions and unrelated headers',async t=>{
  const calls=[];
  const env=new Miniflare({
    modules:true, scriptPath:path.join(__dirname,'pages/public/_worker.js'),
    compatibilityDate:'2026-04-01',host:'127.0.0.1',port:0,
    serviceBindings:{DIRECTORY:async request=>{
      calls.push({headers:request.headers,method:request.method,url:request.url,body:await request.text()});
      return new Response('{"hits":[]}\n',{headers:{'content-type':'application/x-ndjson'}});
    }}
  });
  t.after(()=>env.dispose());
  const endpoint='https://catalogue.example.test/v1/catalogue';
  const body=JSON.stringify({names:['春水']});
  const post=(headers={},url=endpoint)=>env.dispatchFetch(url,{
    method:'POST',body,headers:{cookie:'old=test','x-private':'private','content-type':'application/json',...headers}});
  assert.equal((await post({authorization:'Bearer placeholder'})).status,400);
  assert.equal((await post({},endpoint+'?url=elsewhere')).status,404);
  assert.equal((await post({},endpoint+'/stream')).status,404);
  const response=await post({accept:'application/x-ndjson'});
  assert.equal(await response.text(),'{"hits":[]}\n');
  assert.equal(calls.length,1);
  assert.equal(calls[0].body,body);
  assert.equal(calls[0].url,endpoint);
  assert.equal(calls[0].headers.get('cookie'),null);
  assert.equal(calls[0].headers.get('authorization'),null);
  assert.equal(calls[0].headers.get('x-private'),null);
  assert.equal(calls[0].headers.get('accept'),'application/x-ndjson');
});

test('same-line public links keep the title but never leak share URLs or codes',async t=>{
  const post=(name,id)=>`<div class="tgme_widget_message" data-post="film/${id}"><div class="tgme_widget_message_text">${name}<a href="https://pan.quark.cn/s/${id}">https://pan.quark.cn/s/${id}</a></div></div>`;
  const {send}=await fixture(t,post('名称：蓝海 2023 4K ','good123')+post('蓝海 密码 abcd ','secret123')+post('简介：蓝海 ','wrong123'));
  const r=await send({names:['蓝海']});
  assert.deepEqual((await r.json()).hits,[{title:'蓝海 2023 4K',id:'good123'}]);
});
test('temporary HTML errors do not pass as a complete catalogue wave', async t=>{
  const {send}=await fixture(t,'<html>please retry later</html>');
  assert.equal((await send({names:['蓝海']})).status,503);
});
test('a slow first channel cannot occupy the first four slots',async t=>{
  const {send,calls}=await fixture(t,messages);
  await send({names:['青石','Blue Stone','青青石','青石 1998']});
  const first=calls.slice(0,6).map(r=>new URL(r.url));
  assert.equal(new Set(first.map(u=>u.pathname)).size,6);
  assert.equal(new Set(first.map(u=>u.searchParams.get('q'))).size,4);
  assert.equal(calls.length,29);
});
