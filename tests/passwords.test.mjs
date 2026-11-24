import {test} from 'node:test';
import assert from 'node:assert/strict';
import {Api} from '../dist/api.js';
import {validatePassword,authReturn} from '../dist/passwords.js';
const storage=()=>{const map=new Map();return {getItem:k=>map.get(k)??null,setItem:(k,v)=>map.set(k,String(v)),removeItem:k=>map.delete(k)}};
test('senhas devem coincidir e ter de 8 a 128 caracteres',()=>{
 assert.throws(()=>validatePassword('1234567','1234567'),/8 caracteres/);
 assert.throws(()=>validatePassword('senha-segura','senha-diferente'),/não coincidem/);
 assert.throws(()=>validatePassword('x'.repeat(129),'x'.repeat(129)),/128/);
 assert.equal(validatePassword('  senha com espaços  ','  senha com espaços  '),'  senha com espaços  ');
});
test('cadastro rejeita confirmação divergente antes de qualquer chamada',async()=>{
 const api=new Api(storage());let calls=0;api.request=async()=>{calls++;return {}};
 await assert.rejects(()=>api.signUp('teste@example.com','senha-segura','outra-senha'),/não coincidem/);assert.equal(calls,0);
 await api.signUp('teste@example.com','senha-segura','senha-segura');assert.equal(calls,1);
});
test('recuperação envia somente e-mail, sem senha e sem revelar existência de conta',async()=>{
 const api=new Api(storage());const calls=[];api.request=async(path,options)=>{calls.push({path,...options});return null};
 await api.requestPasswordReset('  teste@example.com  ');
 assert.deepEqual(calls,[{path:'/auth/v1/recover',body:{email:'teste@example.com'}}]);
 await assert.rejects(()=>api.requestPasswordReset('inválido'),/e-mail válido/);
});
test('callback distingue recuperação, confirmação e links expirados',()=>{
 assert.equal(authReturn('#access_token=fake&refresh_token=fake-refresh&expires_in=3600&type=recovery').kind,'recovery');
 assert.equal(authReturn('#access_token=fake&type=signup').kind,'confirmed');
 assert.equal(authReturn('#error=access_denied&error_code=otp_expired').kind,'error');
 assert.equal(authReturn('#access_token=fake&type=recovery').kind,'error');
 assert.equal(authReturn('#secao-do-grupo'),null);
});
test('token recebido é validado no servidor antes de abrir recuperação; falha não troca sessão',async()=>{
 const api=new Api(storage());api.store({user:{id:'admin'},access_token:'normal'});api.request=async()=>{throw Error('Link inválido')};
 await assert.rejects(()=>api.beginRecovery({access_token:'invalid',refresh_token:'invalid',expires_in:3600}));
 assert.equal(api.session.user.id,'admin');assert.equal(api.recovery,null);
});
test('recuperação usa conta validada e mantém sessão separada da sessão normal',async()=>{
 const store=storage(),api=new Api(store);api.store({user:{id:'admin'},access_token:'normal'});
 api.request=async(path,opts)=>{assert.equal(path,'/auth/v1/user');assert.equal(opts.bearer,'recovery-access');return {id:'player',email:'teste@example.com'}};
 await api.beginRecovery({access_token:'recovery-access',refresh_token:'recovery-refresh',expires_in:3600});
 assert.equal(api.session.user.id,'admin');assert.equal(api.recovery.user.id,'player');
 assert.equal(new Api(store).recovery.user.id,'player');
});
test('sem link válido ou com link expirado não altera a senha',async()=>{
 const api=new Api(storage());let calls=0;api.request=async()=>{calls++};
 await assert.rejects(()=>api.resetPassword('nova-senha','nova-senha'),/expirou/);
 api.recovery={access_token:'expired',expires_at:Date.now()-1};
 await assert.rejects(()=>api.resetPassword('nova-senha','nova-senha'),/expirou/);assert.equal(calls,0);
});
test('reset valida confirmação e só usa o token de recuperação para atualizar; limpa sessões',async()=>{
 const api=new Api(storage());api.store({access_token:'normal',user:{id:'admin'}});api.recovery={access_token:'recovery',expires_at:Date.now()+60000};
 const calls=[];api.request=async(path,opts)=>{calls.push({path,...opts});return {}};
 await assert.rejects(()=>api.resetPassword('nova-senha','senha-errada'),/não coincidem/);assert.equal(calls.length,0);
 await api.resetPassword('nova-senha','nova-senha');
 assert.deepEqual(calls[0],{path:'/auth/v1/user',method:'PUT',bearer:'recovery',body:{password:'nova-senha'}});
 assert.equal(calls[1].path,'/auth/v1/logout');assert.equal(api.session,null);assert.equal(api.recovery,null);
});
test('alteração logada exige senha atual correta antes de atualizar',async()=>{
 const api=new Api(storage());api.store({user:{id:'player',email:'teste@example.com'}});let puts=0;
 api.signIn=async()=>{throw Error('Senha atual inválida')};api.request=async()=>{puts++};
 await assert.rejects(()=>api.changePassword('errada','nova-senha','nova-senha'),/atual inválida/);assert.equal(puts,0);
});
test('alteração logada reautentica a própria conta e não armazena senhas',async()=>{
 const store=storage(),api=new Api(store);api.store({user:{id:'player',email:'teste@example.com'}});const calls=[];
 api.signIn=async(email,password)=>{calls.push({email,password})};api.request=async(path,opts)=>{calls.push({path,...opts});return {}};
 await api.changePassword('senha-atual','nova-senha','nova-senha');
 assert.deepEqual(calls[0],{email:'teste@example.com',password:'senha-atual'});
 assert.equal(calls[1].path,'/auth/v1/user');assert.equal(calls[1].auth,true);
 assert.equal(api.session,null);assert.equal(store.getItem('futurofc-web-session-v1'),null);
});
test('requisição HTTP de redefinição usa o bearer de recuperação, nunca a sessão normal',async()=>{
 const originalFetch=globalThis.fetch,calls=[];
 globalThis.fetch=async(url,options)=>{calls.push({url,...options});return new Response('{}',{status:200,headers:{'Content-Type':'application/json'}})};
 try{const api=new Api(storage());api.store({user:{id:'admin'},access_token:'normal-access',expires_at:Math.floor(Date.now()/1000)+3600});api.recovery={access_token:'recovery-access',expires_at:Date.now()+60000};await api.resetPassword('nova-senha','nova-senha');assert.equal(calls[0].method,'PUT');assert.equal(calls[0].headers.Authorization,'Bearer recovery-access');assert.equal(JSON.parse(calls[0].body).password,'nova-senha');assert.equal(calls[1].headers.Authorization,'Bearer recovery-access');assert(calls.every(c=>!c.url.includes('nova-senha')))}finally{globalThis.fetch=originalFetch}
});
