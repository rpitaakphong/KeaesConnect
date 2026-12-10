import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { load, score, databaseAnswerKey } from './verify-ks2-science.mjs';

const app = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const content = path.join(app, 'src/features/tests/content/ks2-english');
const tests = [
  load(path.join(content, 'year-3-pre-test.ts')).ks2Year3EnglishPreTest,
  ...Object.values(load(path.join(content, 'year-4.ts'))),
  ...Object.values(load(path.join(content, 'year-5.ts'))),
  ...Object.values(load(path.join(content, 'year-6.ts'))),
];
// Independently reviewed from each question, rather than copying its grading rule.
const models = {
  '3-pre': ['hungry', 'not', 'hungrily', 'weather', 'fourty', "won't", 'horse’s', { selected: 'inpossible', correction: 'impossible' }, { selected: ['empty','huge'] }, 'noun', { first:'beginning',second:'middle',third:'end' }, { first:"couldn't",second:'heavy' }, 'The family went to Paris on their holiday.', 'because', 'played', 'have', 'river', 'through', '"Stop that!" shouted Jacob.', { selected:['apples','oranges'] }],
  '4-pre': ['international','information','sensation','breathe','dis','happily','submission','bury',['brake','break'],'eight','neighbour','sentences','conclusion',{word1:'surfice',correction1:'surface',word2:'thay',correction2:'they',word3:'gass',correction3:'gas'},'because','many','we','"Let’s go to the park and play football," suggested David.',['its',"it's"],["film's","girls'"]],
  '4-post': ['subway','possibly','preparation','break','im','simply','invention','bawl',['seen','scene'],'prey','sleigh','topic','introductory',{word1:'poeple',correction1:'people',word2:'planit',correction2:'planet',word3:'their',correction3:'there'},'so','some','they','"Who wants ice cream?" asked Dad.',['its',"it's"],["show's","girls'"]],
  '5-pre': ['like','dis','micro','saddest',['knight','night'],'biography','science fiction','separate into pieces',['true','personal'],['fact','opinion'],['il','ir','in'],'anti','transferring',['wary','weary'],'"Stop," the teacher shouted. "You need to listen to me!"',['were','He was going to the park.'],'could','who',['happily','how'],'The girls, who were called Freya and Ella, played in the tree house.'],
  '5-post': ['rely','sub','in','merrily',['led','lead'],'poetry','adventure','pause during an activity',['true','personal'],['fact','opinion'],['il','ir','in'],'sub','travelling',['past','passed'],'Hazel said, "Please can I come too?"',['are','I am going home now.'],'must','whose',['nearby','where'],'The chicken coop, which Harry’s dad had built, had been at the school for years.'],
  '6-pre': ['in','comfortably','stroll','decline','formal','haiku','simile','recounting',['allowed','aloud'],'I read the whole story.',"kittens'",'ballet','thesaurus',['done','did'],['carefully','how'],"can’t",{selected:['The big boy','his new trainers','the running track']},'whose','The thief, who was sneaking around outside, decided not to break in.','We are selling our house; we want someone to buy it soon.'],
  '6-post': ['dis','referred','depart','expensive','informal','nonsense','alliteration','descriptive',['sight','site'],'I threw the ball over there.',"teams'",'gnome','dictionary',['is','are'],['at the beginning of the class','when'],"couldn’t",{selected:['The best defence against sunburn','a strong lotion']},'where','Mr Smith, the butcher, packaged up the meat we had ordered.','Andy owned a cat, a dog and a pony; he kept them in a wooden house.'],
};
const cases = [];
const fullAnswers = {};
const rows = [];
const canon = s => s.replace(/[‘’]/g, "'").replace(/[“”]/g, '"').replace(/[\s\u0085]+/gu,' ').trim().toLowerCase();
function check(test,q,answer,expected,detail) {
  const actual=score({...test,sections:[{id:'audit',label:'Audit',questions:[q]}]},{[q.id]:answer}).total;
  cases.push({testId:test.id,id:q.id,answer,expected,actual,detail});
}
for (const test of tests) {
  const [,year,paper]=test.id.match(/year-(\d)-english-(pre|post)/);
  const model=models[year+'-'+paper];
  const questions=test.sections.flatMap(s=>s.questions);
  assert.equal(questions.length,20);
  assert.equal(test.totalPoints,({3:20,4:25,5:28,6:23})[year]);
  const answers={};
  for (const [i,q] of questions.entries()) {
    let answer=model[i];
    if (Array.isArray(answer)) answer=Object.fromEntries(q.fields.map((f,j)=>[f.id,answer[j]]));
    answers[q.id]=answer;
    const section=test.sections.find(s=>s.questions.includes(q));
    rows.push({testId:test.id,...q,section:section.label,position:i+1});
    check(test,q,answer,q.points,'independent model answer');
    check(test,q,undefined,0,'blank');
    if (q.type==='singleChoice') for (const c of q.choices) check(test,q,c.value,q.grading.parts[0].accepted.some(a=>canon(a)===canon(c.value))?q.points:0,'every choice');
    if (q.type==='multiChoice') {
      for(let mask=0;mask<2**q.choices.length;mask++) {
        const values=q.choices.filter((_,j)=>mask&(1<<j)).map(c=>c.value);
        check(test,q,{selected:values},values.length===answer.selected.length&&values.every(v=>answer.selected.includes(v))?q.points:0,'every checkbox subset');
      }
      check(test,q,{selected:[...answer.selected,answer.selected[0]]},0,'duplicate selection');
    }
    if (q.type==='multiText') {
      const fields=q.fields;
      for(let mask=0;mask<2**fields.length;mask++) {
        const partial=Object.fromEntries(fields.map((f,j)=>[f.id,mask&(1<<j)?answer[f.id]:'']));
        const n=Object.values(partial).filter(Boolean).length;
        const expected=year==='3'?Number(n===fields.length):year==='4'&&q.number===14
          ? [1,2,3].filter(j=>partial['word'+j]&&partial['correction'+j]).length:n;
        check(test,q,partial,expected,'complete partial-credit matrix');
      }
      for(const f of fields) for(const value of f.options||[]) {
        const candidate={...answer,[f.id]:value.value};
        const correct=canon(value.value)===canon(answer[f.id]);
        const expected=correct?q.points:year==='3'?0:q.points-1;
        check(test,q,candidate,expected,'every field option');
      }
    }
    // Smart/straight quotes and Unicode/line-break whitespace must agree in both graders.
    const mutate = fn => typeof answer==='string'?fn(answer):Object.fromEntries(Object.entries(answer).map(([k,v])=>[k,typeof v==='string'?fn(v):v]));
    if(q.type!=='multiChoice') {
      check(test,q,mutate(v=>'\u00a0\u0085'+v.replace(/ /g,'\t\n')+'\ufeff'),q.points,'Unicode whitespace');
      check(test,q,mutate(v=>v.replace(/[‘’]/g,"'").replace(/[“”]/g,'"')),q.points,'straight quotes');
    }
    if(q.type==='text') {
      const exact=q.grading.parts[0].normalizer==='englishExact';
      check(test,q,answer.toUpperCase(),exact?0:q.points,'case sensitivity');
      for(const accepted of q.grading.parts[0].accepted) check(test,q,accepted,q.points,'reviewed accepted alternative');
      if (/[‘’']/.test(answer)) check(test,q,answer.replace(/[‘’']/g,''),0,'apostrophe required');
      if(exact) {
        check(test,q,answer.replace(/[.,;!?“”‘’"']/g,''),0,'assessed punctuation required');
        check(test,q,answer+' extra',0,'full response required');
      }
    }
  }
  assert.equal(score(test,answers).total,test.totalPoints);
  assert.equal(score(test,{}).total,0);
  fullAnswers[test.id]=answers;
}
assert.equal(rows.length,140);
assert.equal(tests.reduce((n,t)=>n+t.totalPoints,0),172);
assert.deepEqual(cases.filter(c=>c.actual!==c.expected),[]);

// Session recovery must preserve a completed result and isolate demo papers.
const require=createRequire(import.meta.url);
const ts=require('typescript');
const storage=new Map();
const exports={};
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(app,'src/features/tests/lib/profile-storage.ts'),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,
  {exports,window:{sessionStorage:{getItem:k=>storage.get(k)??null,setItem:(k,v)=>storage.set(k,v),removeItem:k=>storage.delete(k)}}});
const progress={startedAt:123,result:{total:20,possible:20,sections:{}}};
exports.saveAttemptProgress(tests[0].id,'demo',progress);
assert.deepEqual(JSON.parse(JSON.stringify(exports.loadAttemptProgress(tests[0].id,'demo'))),progress);
assert.equal(exports.loadAttemptProgress(tests[1].id,'demo'),null);
exports.saveAnswers(tests[0].id,'demo',fullAnswers[tests[0].id]);
assert.deepEqual(JSON.parse(JSON.stringify(exports.loadAnswers(tests[0].id,'demo'))),fullAnswers[tests[0].id]);
exports.clearSavedAnswers(tests[0].id,'demo');
assert.deepEqual(JSON.parse(JSON.stringify(exports.loadAnswers(tests[0].id,'demo'))),{});
// Staff listing must honor database activation and remain inactive when offline.
let catalogResponse={data:[],error:null};
const catalogExports={};
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(app,'src/features/admin/admin-api.ts'),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS}}).outputText,
  {exports:catalogExports,require:name=>{assert.equal(name,'@/lib/supabase/client');return {getSupabaseBrowserClient:()=>({from:()=>({select:()=>({order:async()=>catalogResponse})})})};}});
const catalogRows=tests.map(t=>({id:t.id,title:t.title,subject:t.subject,level:t.level,status:'active',total_points:t.totalPoints,app_path:'/tests/'+t.id+'/start'}));
catalogResponse={data:catalogRows,error:null};
let catalog=await catalogExports.listTests();
assert.equal(catalog.filter(t=>fullAnswers[t.id]&&t.status==='active').length,7);
catalogResponse={data:catalogRows.map(t=>({...t,status:'inactive'})),error:null};
catalog=await catalogExports.listTests();
assert.equal(catalog.filter(t=>fullAnswers[t.id]&&t.status==='inactive').length,7);
catalogResponse={data:[{...catalogRows[0],id:'unreviewed-test'}],error:null};
catalog=await catalogExports.listTests();
assert.ok(!catalog.some(t=>t.id==='unreviewed-test'));
assert.equal(catalog.filter(t=>fullAnswers[t.id]&&t.status==='inactive').length,7);
catalogResponse={data:null,error:{message:'offline'}};
catalog=await catalogExports.listTests();
assert.equal(catalog.filter(t=>fullAnswers[t.id]&&t.status==='inactive').length,7);
export { tests, rows, cases, fullAnswers, databaseAnswerKey };
if(process.argv[1]&&path.resolve(process.argv[1])===fileURLToPath(import.meta.url)) console.log('Verified seven English papers, 140 questions, 172/172 model marks, zero for blanks, '+cases.length+' scoring cases, session recovery and catalog activation.');
