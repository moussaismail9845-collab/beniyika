// Server-side scheduled job. Do not bundle into Flutter or run from a browser.
import { pathToFileURL } from 'node:url';

export async function dispatch(config, request = fetch) {
  const { SUPABASE_URL: base, SUPABASE_SERVICE_ROLE_KEY: key, WA_WASH_ID: wash,
    WA_PHONE_NUMBER_ID: sender, WA_TOKEN: token, WA_GRAPH_VERSION: version,
    WA_READY_TEMPLATE: template, WA_TEMPLATE_LANGUAGE: language } = config;
  if (![key, token, base, sender, version, template, language, wash].every(x => typeof x === 'string' && x.trim()) ||
      !/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(base) ||
      !/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(wash) ||
      !/^v[0-9]+\.0$/.test(version) || !/^\d+$/.test(sender) ||
      !/^[a-z0-9_]+$/.test(template) || !/^[a-z]{2,3}(_[A-Z]{2})?$/.test(language)) {
    throw Error('Missing or invalid server settings');
  }
  async function post(url, headers, data) {
    return request(url, {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(12000),
      headers: {'content-type':'application/json', ...headers}, body: JSON.stringify(data)
    });
  }
  async function rpc(name, data) {
    const r = await post(base+'/rest/v1/rpc/'+name,
      {apikey:key, ...(key.startsWith('sb_secret_') ? {} : {Authorization:'Bearer '+key})}, data);
    if (!r.ok) throw Error('Database request failed');
    return r;
  }
  const job = await (await rpc('claim_ready_message',{p_wash:wash})).json();
  if (!job) return 'idle';
  let result = 'unknown', provider = null;
  try {
    if (!/^905\d{9}$/.test(job.to)) throw Error('Invalid destination');
    const response = await post('https://graph.facebook.com/'+version+'/'+sender+'/messages',
      {Authorization:'Bearer '+token}, {
        messaging_product:'whatsapp', to:job.to, type:'template',
        template:{ name:template, language:{code:language} }
      });
    if (response.ok) {
      provider = (await response.json()).messages?.[0]?.id ?? null;
      if (provider) result='accepted';
    } else if (response.status>=400 && response.status<500) result='failed';
  } catch {
    // No retry on an uncertain result. A human must reconcile with Meta.
  }
  await rpc('finish_ready_message',{p_ticket:job.id,p_result:result,p_provider:provider});
  return result;
}
if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  try {
    for (let i=0;i<20;i++) {
      const outcome=await dispatch(process.env);
      if (outcome==='idle') break;
      console.log(outcome);
      if (outcome !== 'accepted') { process.exitCode=1; break; }
    }
  } catch { console.error('Ready dispatcher stopped. Check settings and unresolved claims.'); process.exitCode=1; }
}
