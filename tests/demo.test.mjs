import test from 'node:test';import assert from 'node:assert/strict';import {key,baseOwner,owner,makeProposal,resolve} from '../public/model.mjs';
const d='2026-12-15';
test('date key',()=>assert.equal(key(2026,11,15),d));
test('alternating weeks',()=>assert.notEqual(baseOwner(d),baseOwner('2026-12-22')));
test('swap pending does not change owner',()=>{const p=makeProposal('swap',d,{},'2026-12-22');assert.equal(p.items.length,2);assert.equal(owner(d),p.items[0].from)});
test('atomic simulated swap',()=>{const p=makeProposal('swap',d,{},'2026-12-22');const r=resolve(p,{},true);for(const i of p.items)assert.equal(owner(i.date,r.overrides),i.to)});
test('decline leaves calendar unchanged',()=>assert.deepEqual(resolve(makeProposal('give',d),{},false).overrides,{}));
test('give and request transfer one day',()=>{for(const t of ['give','request'])assert.equal(makeProposal(t,d).items.length,1)});
test('stale baseline rejects all items',()=>{const p=makeProposal('swap',d,{},'2026-12-22');const o={[d]:p.items[0].to};const r=resolve(p,o,true);assert.equal(r.proposal.status,'conflict');assert.deepEqual(r.overrides,o)});
test('terminal replay rejected',()=>{const r=resolve(makeProposal('request',d),{},true);assert.throws(()=>resolve(r.proposal,r.overrides,true))});

test('explicit Dec 22 for Dec 25 swap',()=>{const a='2026-12-22',b='2026-12-25';const p=makeProposal('swap',a,{},b);assert.deepEqual(p.items.map(i=>i.date),[a,b]);const r=resolve(p,{},true);assert.equal(owner(a,r.overrides),owner(b));assert.equal(owner(b,r.overrides),owner(a));assert.equal(Object.keys(r.overrides).length,2)});
test('swap requires explicit distinct opposite-owner date',()=>{assert.throws(()=>makeProposal('swap',d));assert.throws(()=>makeProposal('swap',d,{},d));assert.throws(()=>makeProposal('swap',d,{},'2026-12-16'));assert.throws(()=>makeProposal('swap',d,{},'2026-02-30'))});
