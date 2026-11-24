import {defaults,start,next} from './domain.js';
export function createTwentyMatch(now=Date.now()){
 const s=defaults('Canelada FC · Simulação');s.ca=5;s.cb=0;s.size=6;s.tieA=true;
 s.eventName='20 atletas · primeiro jogo empatado';
 const names=['Gabriel Santos','Lucas Oliveira','Pedro Henrique','Rafael Costa','Bruno Almeida','Matheus Lima','Felipe Rocha','Thiago Martins','André Souza','Diego Pereira','Gustavo Alves','João Vitor','Vinícius Ribeiro','Caio Fernandes','Eduardo Silva','Henrique Nunes','Daniel Melo','Samuel Cardoso'];
 s.athletes=names.map((name,i)=>({id:`sim20-${i}`,name,level:1+i%5,goalkeeper:false,payments:{},receipts:{}}));
 s.athletes.push(...['Marcos Lima','Renan Duarte'].map((name,i)=>({id:`sim20-gk-${i}`,name,level:4,goalkeeper:true,payments:{},receipts:{}})));
 s.arrivalOrder=s.athletes.map(a=>a.id);s.present=[...s.arrivalOrder];
 s.gkA='sim20-gk-0';s.gkB='sim20-gk-1';s.rotation.q=s.athletes.filter(a=>!a.goalkeeper).map(a=>a.id);
 start(s);const firstRound=structuredClone(s.rotation);
 s.rotation=next(s.rotation,s.tieA,s.size);s.paused=s.other*60-90;s.end=now+s.paused*1000;
 s.lastResult='Partida 1: empate em 0 × 0. A equipe A (azul) permaneceu pela vantagem do empate. Segundo jogo em andamento; a equipe azul sai ao final dele.';
 return {state:s,firstRound};
}
