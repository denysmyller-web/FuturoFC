// Run with an absolute path to jsdom/lib/api.js as the first argument.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {pathToFileURL} from 'node:url';
import {renderAuth,renderRecovery} from '../dist/auth-ui.js';
const {JSDOM}=await import(pathToFileURL(process.argv[2]));
const tick=()=>new Promise(resolve=>setImmediate(resolve));
function setup(){const dom=new JSDOM('<div id="app"></div>',{url:'https://app.example.com/'});const original=globalThis.FormData;globalThis.FormData=dom.window.FormData;return {dom,root:dom.window.document.querySelector('#app'),done(){globalThis.FormData=original;dom.window.close()}}}
function submit(dom,root){root.querySelector('form').dispatchEvent(new dom.window.Event('submit',{bubbles:true,cancelable:true}))}
test('cadastro mostra confirmação e bloqueia senhas divergentes sem chamar API',async()=>{
 const {dom,root,done}=setup();try{let calls=0;renderAuth({root,mode:'signup',api:{signUp:async()=>{calls++;return {}}},onMode(){},onAuthenticated(){}});
 const form=root.querySelector('form');assert.equal(form.elements.confirmation.type,'password');assert.equal(form.elements.confirmation.autocomplete,'new-password');form.elements.email.value='teste@example.com';form.elements.password.value='senha-segura';form.elements.confirmation.value='outra-senha';submit(dom,root);await tick();
 assert.equal(calls,0);assert.match(root.querySelector('#auth-error').textContent,/não coincidem/);assert.equal(form.elements.confirmation.getAttribute('aria-invalid'),'true');
 form.elements.confirmation.value='senha-segura';submit(dom,root);await tick();assert.equal(calls,1);assert.equal(root.querySelector('#auth-feedback').hidden,false);assert.match(root.querySelector('#auth-feedback').textContent,/Confira seu e-mail/);
 }finally{done()}
});
test('Esqueci minha senha leva o e-mail já preenchido ao fluxo de recuperação',()=>{
 const {root,done}=setup();try{let selected;renderAuth({root,mode:'login',api:{},onMode:(mode,email)=>selected={mode,email}});assert.equal(root.querySelector('input[name="confirmation"]'),null);root.querySelector('input[name="email"]').value='teste@example.com';root.querySelector('[data-auth-mode="recover"]').click();assert.deepEqual(selected,{mode:'recover',email:'teste@example.com'})}finally{done()}
});
test('formulário de recuperação só pede e-mail e usa retorno genérico',async()=>{
 const {dom,root,done}=setup();try{let destination;renderAuth({root,mode:'recover',email:'teste@example.com',api:{requestPasswordReset:async email=>destination=email},onMode(){}});assert.equal(root.querySelector('input[type="password"]'),null);submit(dom,root);await tick();assert.equal(destination,'teste@example.com');assert.match(root.querySelector('#auth-feedback').textContent,/Se houver uma conta/)}finally{done()}
});
test('nova senha exige confirmação e só envia a alteração quando as duas coincidem',async()=>{
 const {dom,root,done}=setup();try{let calls=0,success=0;const api={recovery:{user:{email:'teste@example.com'}},resetPassword:async(p,c)=>{assert.equal(p,c);calls++}};renderRecovery({root,api,onCancel(){},onSuccess:()=>success++});assert.match(root.textContent,/teste@example.com/);const form=root.querySelector('form');form.elements.password.value='nova-senha';form.elements.confirmation.value='divergente';submit(dom,root);await tick();assert.equal(calls,0);assert.match(root.querySelector('#auth-error').textContent,/não coincidem/);form.elements.confirmation.value='nova-senha';submit(dom,root);await tick();assert.equal(calls,1);assert.equal(success,1)}finally{done()}
});
