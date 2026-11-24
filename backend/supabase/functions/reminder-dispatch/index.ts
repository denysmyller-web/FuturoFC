import webpush from 'npm:web-push@3.6.7';
const url=Deno.env.get('SUPABASE_URL')!,key=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
async function rpc(name:string,body:unknown={}){const r=await fetch(`${url}/rest/v1/rpc/${name}`,{method:'POST',headers:{apikey:key,Authorization:`Bearer ${key}`,'Content-Type':'application/json'},body:JSON.stringify(body),signal:AbortSignal.timeout(20000)});if(!r.ok)throw Error(`RPC ${name} failed (${r.status})`);const text=await r.text();return text?JSON.parse(text):null}
Deno.serve(async request=>{
 if(request.method!=='POST')return new Response('Method not allowed',{status:405});
 const secret=Deno.env.get('REMINDER_CRON_SECRET');
 if(!secret||secret.length<32)return new Response('Dispatcher not configured',{status:503});
 if(request.headers.get('X-Reminder-Secret')!==secret)return new Response('Unauthorized',{status:401});
 const pub=Deno.env.get('VAPID_PUBLIC_KEY'),priv=Deno.env.get('VAPID_PRIVATE_KEY');
 if(!pub||!priv)return new Response('Push not configured',{status:503});
 try{
  webpush.setVapidDetails('mailto:suporte.futurofc@gmail.com',pub,priv);
  const jobs=await rpc('fc_claim_reminders');let sent=0,failed=0;
  // Bounded batches fit the edge execution window. Retry after five-minute lease.
  for(let i=0;i<jobs.length;i+=10)await Promise.all(jobs.slice(i,i+10).map(async(job:any)=>{
   let success=false,gone=false;
   try{const parsed=new URL(job.endpoint);if(parsed.protocol!=='https:'||!['fcm.googleapis.com','updates.push.services.mozilla.com','web.push.apple.com'].includes(parsed.hostname)&&!/^[-a-z0-9.]+\.notify\.windows\.com$/.test(parsed.hostname))throw Error('Push host not allowed');await webpush.sendNotification(job.subscription,JSON.stringify(job.payload),{TTL:3600,urgency:'normal',timeout:10000});success=true;sent++}
   catch(e){gone=[404,410].includes((e as {statusCode?:number}).statusCode||0);failed++}
   await rpc('fc_ack_reminder',{p_event:job.eventId,p_endpoint:job.endpoint,p_success:success,p_gone:gone});
  }));
  return Response.json({sent,failed});
 }catch{return new Response('Reminder dispatch failed',{status:500})}
});
