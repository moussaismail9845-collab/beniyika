const {test}=require('node:test');
const assert=require('node:assert/strict');
const vm=require('node:vm');
const fs=require('node:fs');
const path=require('node:path');
const scope='https://example.test/beniyika/';
const version='a'.repeat(40);
const worker=fs.readFileSync(path.join(__dirname,'../../tools/offline-worker.js'),'utf8')
 .replace('__REVISION__',version).replace('__PUBLIC_ASSETS__',JSON.stringify({'index.html':'expected','release.json':'expected','root.js':'expected'}));
function fixture(fail=false) {
 const events={}, assets=new Map(),removed=[], downloads=[];
 const api={self:{registration:{scope},clients:{claim:async()=>{}},addEventListener:(key,fn)=>events[key]=fn},
  caches:{
   keys:async()=>['unrelated', 'otowashio-shell:'+scope+':old', 'otowashio-shell:'+scope+':'+version],
   delete:async k=>removed.push(k),
   open:async()=>({put:async(k,v)=>assets.set(k,v),match:async k=>assets.get(k)})
  },
  URL,fetch:async(url,options)=>{
   assert.equal(options.credentials,'omit');assert.equal(options.integrity,'sha256-expected');
   downloads.push(url); if(fail&&url.endsWith('root.js'))throw Error('interrupted');
   return {ok:true,type:'basic',url};
  }
 };
 vm.runInNewContext(worker,api);
 const run=k=>{let work;events[k]({waitUntil:promise=>work=promise});return work};
 const get=(url,method='GET',auth=false)=>{
  let response;
  events.fetch({request:{url,method,mode:'navigate',headers:{has:k=>k==='authorization'&&auth}},respondWith:p=>response=p});
  return response;
 };
 return {run,get,assets,removed,downloads};
}
test('cache only immutable build inventory, never orders, tokens, private headers or other scopes',async()=>{
 const {run,get,assets,removed,downloads}=fixture();
 await run('install');await run('activate');
 assert.deepEqual(removed,['otowashio-shell:'+scope+':old']);
 assert.equal((await get(scope+'?track=private')).url,scope+'index.html');
 assert.equal((await get(scope+'release.json?t=121')).url,scope+'release.json');
 for(const url of [scope+'rest/v1/orders',scope+'user-photo.jpg','https://other.test/root.js'])assert.equal(get(url),undefined);
 assert.equal(get(scope+'root.js','POST'),undefined);
 assert.equal(get(scope+'root.js','GET',true),undefined);
 assert.equal(downloads.length,3);
 assert.ok([...assets.keys()].every(url=>!url.includes('?')));
});
test('interrupted replacement never deletes working releases',async()=>{
 const {run,removed}=fixture(true);
 await assert.rejects(run('install'),/interrupted/);
 assert.deepEqual(removed,[]);
});
