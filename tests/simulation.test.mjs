import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createTwentyMatch} from '../dist/simulation.js';
import {remaining,next} from '../dist/domain.js';
test('20 atletas: empate preserva azul pela vantagem e inicia o segundo jogo',()=>{
 const now=Date.parse('2026-11-24T22:00:00Z');const {state:s,firstRound}=createTwentyMatch(now);
 assert.equal(s.athletes.length,20);assert.equal(s.athletes.filter(a=>a.goalkeeper).length,2);
 assert.equal(s.present.length,20);assert.equal(s.arrivalOrder.length,20);
 assert.equal(s.rotation.round,2);assert.equal(s.tieA,true);assert.equal(s.ca,5);
 assert.deepEqual(s.rotation.a,firstRound.a);assert.equal(s.rotation.sa,2);
 assert.equal(s.rotation.a.length,6);assert.equal(s.rotation.b.length,6);assert.equal(s.rotation.q.length,6);
 assert.deepEqual(s.rotation.b,firstRound.q);
 assert.equal(new Set([...s.rotation.a,...s.rotation.b,...s.rotation.q]).size,18);
 assert(![...s.rotation.a,...s.rotation.b,...s.rotation.q].includes(s.gkA));
 assert.equal(remaining(s,now),330);assert.equal(remaining(s,now+10000),320);
 const third=next(s.rotation,true,s.size);assert.deepEqual(third.b,s.rotation.b);
 assert(s.rotation.a.every(id=>third.q.includes(id)));assert.deepEqual(third.a,s.rotation.q);
 assert(s.lastResult.includes('empate em 0 × 0'));
});
