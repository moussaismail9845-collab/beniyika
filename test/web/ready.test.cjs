const test = require('node:test');
const assert = require('node:assert/strict');
const cfg = {SUPABASE_URL:'https://fixture.supabase.co', SUPABASE_SERVICE_ROLE_KEY:'db-test',
 WA_WASH_ID:'00000000-0000-0000-0000-000000000011', WA_PHONE_NUMBER_ID:'123',WA_TOKEN:'meta-test',
 WA_GRAPH_VERSION:'v23.0',WA_READY_TEMPLATE:'ready_notice',WA_TEMPLATE_LANGUAGE:'tr'};
for (const outcome of ['accepted','unknown','failed','idle']) {
 test('official ready notification, simulated provider '+outcome, async()=>{
  const {dispatch}=await import('../../tools/notifications/ready.mjs');
  let calls=0, recorded;
  const result=await dispatch(cfg, async(url,options)=>{
   const data=JSON.parse(options.body);
   if (url.endsWith('/claim_ready_message')) {
    assert.equal(data.p_wash,cfg.WA_WASH_ID);
    return Response.json(outcome==='idle'?null:{id:'test',to:'905000000000'});
   }
   if (url.endsWith('/finish_ready_message')){
    assert.equal(data.p_ticket,'test'); recorded=data.p_result;return new Response(null,{status:204});
   }
   calls++;
   assert.equal(url,'https://graph.facebook.com/v23.0/123/messages');
   assert.equal(options.headers.Authorization,'Bearer meta-test');
   assert.equal(data.template.name,'ready_notice');
   assert.equal(data.messaging_product,'whatsapp');
   if(outcome==='unknown') throw Error('response lost');
   if(outcome==='failed')return new Response(null,{status:400});
   return Response.json({messages:[{id:'test-accepted'}]});
  });
  assert.equal(calls,outcome==='idle'?0:1);
  assert.equal(result,outcome);
  assert.equal(recorded,outcome==='idle'?undefined:outcome);
 });
}
