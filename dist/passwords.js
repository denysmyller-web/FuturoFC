export function validatePassword(password,confirmation){
 if(typeof password!=='string'||password.length<8)throw Error('Use uma senha de pelo menos 8 caracteres.');
 if(password.length>128)throw Error('Use uma senha de até 128 caracteres.');
 if(password!==confirmation)throw Error('As senhas não coincidem. Digite a mesma senha nos dois campos.');
 return password;
}
export function authReturn(hash){
 const p=new URLSearchParams(hash.replace(/^#/,''));
 if(p.has('error')||p.has('error_code'))return {kind:'error',message:'O link de confirmação ou recuperação expirou ou é inválido. Solicite um novo link.'};
 if(!p.has('access_token'))return p.has('refresh_token')||p.get('type')==='recovery'?{kind:'error',message:'Link de recuperação incompleto. Solicite outro e-mail.'}:null;
 if(p.get('type')!=='recovery')return {kind:'confirmed'};
 const seconds=Number(p.get('expires_in')||3600);
 if(!p.get('refresh_token')||!Number.isFinite(seconds)||seconds<=0||seconds>86400)return {kind:'error',message:'Link de recuperação inválido. Solicite outro e-mail.'};
 return {kind:'recovery',access_token:p.get('access_token'),refresh_token:p.get('refresh_token'),expires_in:seconds};
}
