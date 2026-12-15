// Pure fictional demo logic; not production custody rules.
export function key(y,m,d){return [y,String(m+1).padStart(2,'0'),String(d).padStart(2,'0')].join('-')}
export function baseOwner(date){const day=Date.parse(date+'T00:00:00Z')/86400000;return ((day%14+14)%14)<7?'A':'B'}
export function owner(date,overrides={}){return overrides[date]??baseOwner(date)}
export function other(p){return p==='A'?'B':'A'}
export function makeProposal(type,date,overrides={}){if(!['swap','give','request'].includes(type))throw Error('Unknown action');const from=owner(date,overrides);const items=[{date,from,to:other(from)}];if(type==='swap'){for(let i=1;i<=31;i++){const d=new Date(Date.parse(date+'T00:00:00Z')+i*86400000).toISOString().slice(0,10);if(owner(d,overrides)!==from){items.push({date:d,from:other(from),to:from});break}}if(items.length!==2)throw Error('No opposite day in demo range')}return {type,items,status:'pending'}}
export function resolve(p,overrides,accept){if(p.status!=='pending')throw Error('Already resolved');if(!accept)return {proposal:{...p,status:'declined'},overrides};if(p.items.some(i=>owner(i.date,overrides)!==i.from))return {proposal:{...p,status:'conflict'},overrides};return {proposal:{...p,status:'accepted'},overrides:{...overrides,...Object.fromEntries(p.items.map(i=>[i.date,i.to]))}}}
