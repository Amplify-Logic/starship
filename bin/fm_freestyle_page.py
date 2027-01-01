"""What bin/fm-web.py's page shows for Freestyle: the header button, the
conversation view, its Settings part, its look and its script.

bin/fm_freestyle.py owns the conversation itself and docs/freestyle.md is the
owner's guide. The script opens the microphone only on a press of the button,
sends the sound to this page's own server and nowhere else, and shows the
server's events. The button and the red sign stay in the header the whole
time the microphone is open, folded header included.
"""

CSS = r"""
/* Freestyle: the button in the header, red for as long as the microphone is open. */
.fs-btn{flex:none;display:inline-flex;align-items:center;gap:.45rem;border:1px solid var(--here);background:var(--here-bg);color:var(--ink);border-radius:999px;padding:.22rem .8rem;font-size:.84rem;font-weight:600;white-space:nowrap}
.fs-btn:hover{border-color:var(--ink-2)}
.fs-show{flex:none;border:1px solid var(--hull-line);background:transparent;color:var(--hull-2);border-radius:.5rem;padding:.2rem .5rem;font-size:.81rem;font-weight:600;white-space:nowrap}
.fs-show:hover{color:var(--hull-ink);border-color:var(--edge)}
.fs-btn:disabled{opacity:.7;cursor:default}
.fs-btn .lamp-dot{width:.56rem;height:.56rem;border-radius:50%;border:1.5px solid var(--here)}
.fs-btn.on{background:#A63D2F;border-color:#A63D2F;color:#FFF}
.fs-btn.on .lamp-dot,.fs-sign i{background:currentColor;border-color:currentColor;animation:fs-breathe 2.4s ease-in-out infinite}
.fs-btn .t{font-variant-numeric:tabular-nums;font-weight:500}
@keyframes fs-breathe{50%{opacity:.35}}
body.fs-open .main:not(#freestyle),body.fs-open .side-switch,body.fs-open .keystrip{display:none!important}
#freestyle.main{display:block}
#freestyle .pane{height:100%;max-width:60rem;margin:0 auto}
.fs-head{display:flex;align-items:center;gap:.5rem .9rem;flex-wrap:wrap;padding:.7rem 1.1rem;border-bottom:1px solid var(--line)}
.fs-head h2{font-size:1rem;font-weight:600}
.fs-sign{display:inline-flex;align-items:center;gap:.4rem;font-size:.84rem;font-weight:600;color:#A63D2F}
:root[data-theme="dark"] .fs-sign{color:#EE9A8B}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]) .fs-sign{color:#EE9A8B}}
.fs-sign i{width:.56rem;height:.56rem;border-radius:50%}
.fs-stage{font-size:.875rem;color:var(--ink-2)}
.fs-stage.busy{color:var(--here);font-weight:600}
.fs-head .btn{margin-left:auto}
.fs-voices{display:flex;flex-wrap:wrap;gap:.4rem;align-items:center;padding:.55rem 1.1rem 0}
.fs-voice{display:inline-flex;align-items:center;gap:.4rem;border:1px solid var(--line);background:var(--surface);border-radius:999px;padding:.15rem .7rem;font-size:.84rem}
.fs-voice:hover{border-color:var(--edge)}
.fs-voice input{width:8rem;border:0;background:none;outline:none;padding:0}
.fs-dot{width:.56rem;height:.56rem;border-radius:50%;flex:none;background:var(--here)}
.v1{background:var(--work-lamp)}.v2{background:var(--done-lamp)}.v3{background:var(--you-lamp)}.v4{background:var(--ink-2)}
.fs-log{flex:1;min-height:0;overflow-y:auto;padding:1rem 1.1rem 1.5rem;font-family:ui-serif,"Iowan Old Style",Charter,Georgia,serif;font-size:1.125rem;line-height:1.55}
.fs-log>*{max-width:44rem;margin-inline:auto}
.fs-said{margin-block:.85rem;overflow-wrap:anywhere}
.fs-who{display:flex;align-items:center;gap:.4rem;font-family:var(--font);font-size:.78rem;color:var(--ink-2);line-height:1.4}
/* Who else may have said a line: one press puts it right. Beside the name, and quiet until the line is pointed at. */
.fs-move{display:inline-flex;flex-wrap:wrap;gap:.3rem;margin-left:.4rem;opacity:0}
.fs-said:hover .fs-move,.fs-move:focus-within{opacity:1}
@media (hover:none){.fs-move{opacity:1}}
.fs-move button{border:1px solid var(--line);background:var(--surface);color:var(--ink-2);border-radius:999px;padding:0 .55rem;font-size:.78rem;line-height:1.5}
.fs-move button:hover,.fs-move button:focus-visible{color:var(--ink);border-color:var(--edge)}
.fs-answer{margin-block:1.25rem;padding:.8rem 1rem;background:var(--here-bg);border-radius:.25rem 1rem 1rem 1rem;white-space:pre-wrap;overflow-wrap:anywhere}
.fs-answer .fs-who{color:var(--here);font-weight:600;white-space:normal}
.fs-hand{margin-block:1rem;padding:.65rem .9rem;border:1px solid var(--line);border-radius:.75rem;font-family:var(--font);font-size:.9rem;line-height:1.45;overflow-wrap:anywhere}
.fs-hand b{font-weight:600}
.fs-hand summary{cursor:pointer;color:var(--ink-2);font-size:.84rem;margin-top:.15rem}
.fs-hand .ask{color:var(--ink-2);margin-top:.2rem;white-space:pre-wrap}
.fs-hand .reply{margin-top:.45rem;padding-top:.45rem;border-top:1px solid var(--line);white-space:pre-wrap}
.fs-live{margin-block:.85rem;color:var(--ink-2);font-style:italic;min-height:1.6em}
.fs-foot{padding:.55rem 1.1rem .7rem;border-top:1px solid var(--line);font-size:.84rem;color:var(--ink-2)}
.fs-foot:empty{display:none}
.fs-note{font-family:var(--font);font-size:.94rem;line-height:1.5;margin-block:.9rem}
.fs-note.bad{color:var(--you)}
.fs-note.hint{padding:.5rem .8rem;border:1px solid var(--here);background:var(--here-bg);color:var(--ink);border-radius:.6rem}
.fs-note li{margin:.4rem 0 .4rem 1.1rem;list-style:disc}
.fs-note code{background:var(--code);padding:.1em .35em;border-radius:.3em;font-size:.86em;overflow-wrap:anywhere}
.fs-log h3{font-size:1.5rem;font-weight:500;line-height:1.25;margin-block:.4rem .5rem}
.fs-sum{white-space:pre-wrap;margin-block:.6rem 1rem}
.fs-row{display:flex;gap:.5rem;flex-wrap:wrap;align-items:center;font-family:var(--font);margin-block:.8rem}
.fs-kept{font-family:var(--font);font-size:.94rem}
.fs-kept li{display:flex;gap:.3rem .8rem;align-items:baseline;flex-wrap:wrap;padding:.55rem 0;border-top:1px solid var(--line)}
.fs-kept .what{flex:1 1 16rem;min-width:0;overflow-wrap:anywhere}
.fs-kept .meta{display:block;font-size:.81rem;color:var(--ink-2)}
@media (max-width:61rem){#freestyle .pane{height:auto;min-height:70dvh}.fs-log{overflow:visible}}
"""

BUTTON_HTML = """<button class="fs-show" id="fsShow" type="button" hidden>Show the conversation</button>
<button class="fs-btn" id="fsBtn" type="button" aria-pressed="false" title="Talk freely with Starship"><span class="lamp-dot" aria-hidden="true"></span><span class="w">Freestyle</span><span class="t" id="fsTime"></span></button>"""

VIEW_HTML = """<main class="main" id="freestyle" hidden>
<section class="pane" aria-label="Freestyle">
<div class="fs-head"><h2>Freestyle</h2>
<span class="fs-sign" id="fsSign" hidden><i aria-hidden="true"></i>Microphone on</span>
<span class="fs-stage" id="fsStage" role="status"></span>
<button class="btn small" id="fsHide" type="button">Back to the page</button></div>
<div class="fs-voices" id="fsVoices" aria-label="Voices"></div>
<div class="fs-log" id="fsLog" tabindex="0" aria-label="The conversation"></div>
<div class="fs-foot" id="fsFoot"></div>
</section></main>"""

SETTINGS_HTML = """<div class="set"><div class="lbl">Freestyle</div>
<button class="btn small" id="fsEarlier" type="button">Earlier conversations</button>
<label class="switch"><input id="fsTone" type="checkbox">Soft sound when Starship hears its name</label>
<p class="hint">The words and a short summary are kept on this Mac until you press Delete; the sound is never kept.</p></div>"""

# Runs on the browser's audio thread: gathers a tenth of a second of sound as
# 16-bit samples and hands it to the page.
EARS_JS = r"""
class Ears extends AudioWorkletProcessor{
  constructor(){super();this.size=Math.round(sampleRate/10);this.fresh();}
  fresh(){this.part=new Int16Array(this.size);this.at=0;}
  process(inputs){
    const sound=inputs[0]&&inputs[0][0];
    if(sound)for(let i=0;i<sound.length;i++){
      const v=Math.max(-1,Math.min(1,sound[i]));this.part[this.at++]=v<0?v*32768:v*32767;
      if(this.at===this.size){this.port.postMessage(this.part.buffer,[this.part.buffer]);this.fresh();}
    }
    return true;
  }
}
registerProcessor('ears',Ears);
"""

JS = r"""
(function(){
'use strict';
const $=id=>document.getElementById(id),CSRF=document.body.dataset.csrf;
const button=$('fsBtn'),view=$('freestyle'),log=$('fsLog'),foot=$('fsFoot');
const STAGES={warming:'Getting ready. You can already talk.',listening:'Listening',called:'Starship heard you',
  thinking:'Thinking',looking:'Looking in your notes',answering:'Answering',ending:'Finishing and saving the conversation'};
const HANDED={sending:'Passing this on',sent:'Passed to the main first mate',working:'The main first mate is on it',
  done:'The main first mate is done',failed:'This could not be passed on; nothing was started',
  unsure:'It is not known whether this reached the main first mate. Check there before you ask again'};
const HOW='Say “Starship”, or ask a question and pause. Click a voice to name it, or say “This is Alex”. A name can change a few seconds after a line shows; if one stays wrong, point at the line and press the right name.';
/* The conversation under way or just ended, the event stream, and this page's own open microphone. */
let talk=null,events=null,mic=null,starting=false,about=null,nodes=new Map(),liveNode=null,showing='',hintBack=0;

function el(tag,cls,text){const e=document.createElement(tag);if(cls)e.className=cls;if(text!==undefined)e.textContent=text;return e;}
function put(parent){for(let i=1;i<arguments.length;i++)if(arguments[i])parent.appendChild(arguments[i]);return parent;}
function press(words,act,cls){const b=el('button','btn small'+(cls?' '+cls:''),words);b.type='button';b.addEventListener('click',act);return b;}
function pref(key,on){try{if(on===undefined)return localStorage.getItem(key);localStorage.setItem(key,on?'1':'0');}catch(e){}return null;}
async function ask(what,leaving){
  try{const r=await fetch('/api/freestyle',{method:'POST',credentials:'same-origin',keepalive:!!leaving,
      headers:{'Content-Type':'application/json','X-FM-CSRF':CSRF},body:JSON.stringify(what)});return await r.json();}
  catch(e){return {ok:false,said:'Starship could not be reached; try again.'};}
}
async function look(){
  try{const r=await fetch('/api/freestyle',{credentials:'same-origin'});if(r.ok)about=await r.json();}catch(e){}
  return about;
}

/* ---- the view ---- */
function isOpen(){return document.body.classList.contains('fs-open');}
function openView(){document.body.classList.add('fs-open');view.hidden=false;drawButton();}
function closeView(){document.body.classList.remove('fs-open');view.hidden=true;drawButton();}
function clock(seconds){const s=Math.max(0,Math.floor(seconds)),m=Math.floor(s/60),h=Math.floor(m/60),two=n=>String(n).padStart(2,'0');
  return h?h+':'+two(m%60)+':'+two(s%60):m+':'+two(s%60);}
function on(){return !!(talk&&talk.on);}
function drawButton(){
  const live=on()||!!mic;
  button.classList.toggle('on',live);button.setAttribute('aria-pressed',String(live));button.disabled=starting;
  button.querySelector('.w').textContent=live?'Stop Freestyle':'Freestyle';
  button.title=live?'Turn the microphone off and end the conversation':'Talk freely with Starship';
  $('fsTime').textContent=on()?clock((Date.now()-Date.parse(talk.started))/1000):'';
  $('fsShow').hidden=!live||isOpen();$('fsSign').hidden=!live;
  const title=document.title.replace(/^● /,'');document.title=live?'● '+title:title;
}
setInterval(()=>{if(on())drawButton();},1000);
function drawStage(){
  const e=$('fsStage'),stage=talk&&talk.stage;
  e.textContent=(showing==='talk'&&STAGES[stage])||'';
  e.classList.toggle('busy',['called','thinking','looking','answering'].includes(stage));
}
/* The view follows new words only while its reader is at the end. */
function atEnd(){return log.scrollHeight-log.scrollTop-log.clientHeight<80;}
function following(change){const stick=atEnd();change();if(stick)log.scrollTop=log.scrollHeight;}

function voiceName(n,voices){const v=voices.find(x=>x.n===n);return v?v.name:'A voice';}
function dot(n){return el('span','fs-dot v'+((n-1)%5));}
function drawItem(item,voices){
  let box;
  if(item.kind==='said'){
    box=el('div','fs-said');const who=el('div','fs-who');put(who,dot(item.voice),el('span','name',voiceName(item.voice,voices)));
    who.dataset.voice=item.voice;who.dataset.item=item.id;drawMoves(who,voices);put(box,who,el('div','words',item.text));
  }else if(item.kind==='answer'){
    box=el('div','fs-answer');put(box,el('div','fs-who','Starship'),el('div','words',item.text));
  }else{
    box=el('div','fs-hand');const more=el('details');put(more,el('summary','','What was passed on'),el('div','ask',item.ask));
    put(box,el('b','',HANDED[item.state]||''),more);
    const word=item.reply||(item.progress||[]).slice(-1)[0];if(word)put(box,el('div','reply',word));
  }
  box.dataset.kind=item.kind;
  return box;
}
/* The other voices beside a line's own, while the conversation is on. */
function drawMoves(who,voices){
  const old=who.querySelector('.fs-move');if(old)old.remove();
  if(!on()||showing!=='talk')return;
  const others=voices.filter(v=>v.n!==Number(who.dataset.voice)).concat({n:0,name:'Someone else'}),box=el('span','fs-move');
  others.forEach(v=>{const b=el('button','',v.name);b.type='button';b.title='This line was '+(v.n?v.name:'someone else');
    b.setAttribute('aria-label','Move this line to '+(v.n?v.name:'someone else'));
    b.addEventListener('click',async()=>{drawPressed(await ask({do:'move',item:who.dataset.item,voice:v.n}));});put(box,b);});
  put(who,box);
}
function drawVoices(){
  const box=$('fsVoices'),voices=showing==='talk'&&talk?talk.voices:[];
  if(box.querySelector('input'))return;
  box.replaceChildren.apply(box,voices.map(v=>{
    const b=el('button','fs-voice');b.type='button';b.title='Name this voice';put(b,dot(v.n),el('span','',v.name));
    b.addEventListener('click',()=>nameVoice(b,v));return b;}));
  log.querySelectorAll('.fs-who[data-voice]').forEach(w=>{
    if(talk&&showing!=='kept'){w.querySelector('.name').textContent=voiceName(Number(w.dataset.voice),talk.voices);drawMoves(w,talk.voices);}});
}
function nameVoice(chip,voice){
  const form=el('span','fs-voice'),input=el('input');input.value=voice.named?voice.name:'';input.maxLength=40;
  input.placeholder=voice.name;input.setAttribute('aria-label','Name for '+voice.name);put(form,dot(voice.n),input);
  chip.replaceWith(form);input.focus();
  let over=false;
  const finish=keep=>{if(over)return;over=true;const name=input.value.trim();input.remove();
    if(keep&&name&&name!==voice.name)ask({do:'name',voice:voice.n,name:name});drawVoices();};
  input.addEventListener('keydown',e=>{if(e.key==='Enter')finish(true);else if(e.key==='Escape')finish(false);e.stopPropagation();});
  input.addEventListener('blur',()=>finish(true));
}
function drawLive(live){
  if(!liveNode)return;
  const who=live&&talk&&live.voice?voiceName(live.voice,talk.voices)+': ':'';
  following(()=>{liveNode.textContent=live?who+live.text:'';});
}
function putItem(item){
  /* A line that two people said is cut in two: the new part comes right after the other. */
  const at=talk.items.findIndex(x=>x.id===item.id),after=at<0&&item.after?talk.items.findIndex(x=>x.id===item.after):-1;
  if(at>=0)talk.items[at]=item;else if(after>=0)talk.items.splice(after+1,0,item);else talk.items.push(item);
  if(showing!=='talk')return;
  following(()=>{const box=drawItem(item,talk.voices),old=nodes.get(item.id),was=old&&old.querySelector('details[open]');
    if(was)box.querySelector('details').open=true;const next=after>=0&&talk.items[after+2];
    if(old)old.replaceWith(box);else log.insertBefore(box,next&&nodes.get(next.id)||liveNode);nodes.set(item.id,box);});
}
function drawTalk(){
  showing='talk';nodes=new Map();liveNode=el('div','fs-live');
  log.replaceChildren();
  if(!talk.items.length&&talk.on)put(log,el('p','fs-note','Just talk. Everyone in the room can join; Starship listens, tells the voices apart and answers when it is called or when a question is left open.'),
    el('p','fs-note','The words are saved on this Mac and can be deleted.'));
  talk.items.forEach(item=>{const box=drawItem(item,talk.voices);nodes.set(item.id,box);put(log,box);});
  put(log,liveNode);foot.textContent=HOW+' Press Stop Freestyle to end.';
  drawVoices();drawStage();drawTrouble(talk.trouble);drawHint(talk.hint);drawLive(talk.live);log.scrollTop=log.scrollHeight;
}
function drawTrouble(words){
  const old=$('fsTrouble');if(old)old.remove();
  if(words&&liveNode&&liveNode.parentNode)following(()=>{const p=el('p','fs-note bad',words);p.id='fsTrouble';p.setAttribute('role','alert');log.insertBefore(p,liveNode);});
}
/* What would help to tell the voices apart. */
function drawHint(words){
  const old=$('fsHint');if(old)old.remove();
  if(words&&on()&&liveNode&&liveNode.parentNode)following(()=>{const p=el('p','fs-note hint',words);p.id='fsHint';p.setAttribute('role','status');log.insertBefore(p,liveNode);});
}
/* A press that failed says so for a moment, in the hint's place. */
function drawPressed(a){
  const back=()=>drawHint(talk&&talk.hint);clearTimeout(hintBack);
  if(a.ok)back();else{drawHint(a.said);hintBack=setTimeout(back,8000);}
}
function title(summary){return (summary||'').split('\n')[0].trim();}
function rest(summary){return (summary||'').split('\n').slice(1).join('\n').trim();}
function when(iso){return new Date(iso).toLocaleString([],{weekday:'short',day:'numeric',month:'long',hour:'2-digit',minute:'2-digit'});}

/* The kept conversations, each with Read and a one-click Delete. */
function keptList(sessions){
  const list=el('ul','fs-kept');
  sessions.forEach(s=>{const li=el('li'),what=el('div','what',title(s.summary)||'A conversation');
    put(what,el('span','meta',when(s.started)+', '+clock(s.seconds)+(s.voices.length?', '+s.voices.join(', '):'')));
    put(li,what,press('Read',()=>read(s.id)),press('Delete',()=>remove(s.id)));list.appendChild(li);});
  return list;
}
async function drawHome(words,bad){
  showing='home';nodes=new Map();liveNode=null;drawVoices();drawStage();foot.textContent='';
  await look();if(showing!=='home')return;
  log.replaceChildren();
  if(words)put(log,el('p','fs-note'+(bad?' bad':''),words));
  if(about&&!about.ready)drawSetup();
  else put(log,el('h3','','Talk freely with Starship'),el('p','fs-note','Press Freestyle at the top and just talk, alone or with others.'));
  if(about&&about.sessions.length)put(log,el('h3','','Earlier conversations'),keptList(about.sessions));
  log.scrollTop=0;
}
function drawSetup(){
  put(log,el('h3','','Freestyle is '+(about.enabled?'almost ready':'off')),
    el('p','fs-note','Talk with Starship out loud, alone or with others. It tells the voices apart, answers in a few seconds from your notes and plans, and passes real work to the main first mate.'));
  if(about.missing.length){const box=el('div','fs-note'),list=el('ul');put(box,el('b','','What is missing'),list);
    about.missing.forEach(m=>{const li=el('li'),cut=m.split('run: ');li.textContent=cut[0]+(cut[1]?'run:':'');
      if(cut[1])put(li,document.createElement('br'),el('code','',cut[1]));list.appendChild(li);});put(log,box);}
  put(log,el('p','fs-note','While it is on, the sound from your microphone goes to Deepgram, which writes it down, and the words go to Claude with your notes. The words and a summary stay on this Mac; the sound is never kept. Tell everyone in the room before you start.'));
  const row=el('div','fs-row');
  if(!about.enabled)put(row,press('Turn Freestyle on',async()=>{const a=await ask({do:'turn-on'});
    if(a.ok)drawHome(a.missing.length?'':'Freestyle is on. Press Freestyle at the top to begin.');else drawHome(a.said,true);},'primary'));
  put(row,press('Look again',()=>drawHome()));put(log,row);
}
function drawEnded(words,id,summary,kept){
  showing='ended';drawStage();drawVoices();drawHint('');if(liveNode)liveNode.textContent='';
  const head=el('div');
  put(head,el('h3','',title(summary)||(kept?'The conversation is saved':'No words were written down, so nothing was kept')),
    rest(summary)?el('div','fs-sum',rest(summary)):null,words?el('p','fs-note bad',words):null);
  const row=el('div','fs-row');
  if(kept)put(row,press('Delete this conversation',()=>remove(id)));
  put(row,press('Earlier conversations',()=>drawHome()));put(head,row);log.prepend(head);log.scrollTop=0;
  foot.textContent=kept?'The words and this summary are kept on this Mac only.':'';
}
async function read(id){
  let kept=null;try{const r=await fetch('/api/freestyle/session?id='+encodeURIComponent(id),{credentials:'same-origin'});if(r.ok)kept=await r.json();}catch(e){}
  if(!kept){drawHome('That conversation is not here any more.',true);return;}
  showing='kept';drawVoices();drawStage();log.replaceChildren();liveNode=null;
  put(log,el('p','fs-who',when(kept.started)+', '+clock(kept.seconds)),el('h3','',title(kept.summary)||'A conversation'));
  if(rest(kept.summary))put(log,el('div','fs-sum',rest(kept.summary)));
  kept.items.forEach(item=>put(log,drawItem(item,kept.voices)));
  put(log,put(el('div','fs-row'),press('Earlier conversations',()=>drawHome()),press('Delete this conversation',()=>remove(id))));
  foot.textContent='';log.scrollTop=0;
}
async function remove(id){const a=await ask({do:'delete',id:id});if(a.ok&&talk&&talk.id===id)talk=null;drawHome(a.ok?'Deleted.':a.said,!a.ok);}

/* ---- what the server says ---- */
function follow(){
  if(events)return;
  events=new EventSource('/api/freestyle/events');
  const hear=(name,act)=>events.addEventListener(name,e=>act(JSON.parse(e.data)));
  hear('state',d=>{
    if(d.session){talk=d.session;if(talk.on||mic||showing==='talk')drawTalk();}
    else if(talk&&talk.on){talk.on=false;closeMic();if(showing==='talk')drawHome('The conversation ended.');}
    drawButton();});
  /* The last conversation may still be finishing when the next is on; only this page's own one counts. */
  const mine=(name,act)=>hear(name,d=>{if(talk&&d.talk===talk.id)act(d);});
  mine('stage',d=>{talk.stage=d.stage;if(d.stage==='ending'){talk.on=false;closeMic(talk.id);}drawStage();drawButton();});
  mine('called',()=>{if(mic&&pref('fm-freestyle-tone')!=='0')tone();});
  mine('voices',d=>{talk.voices=d.voices;drawVoices();});
  mine('live',d=>{if(showing==='talk')drawLive(d.live);});
  mine('item',d=>putItem(d));
  mine('delta',d=>{const item=talk.items.find(x=>x.id===d.id);if(!item)return;item.text+=d.text;
    const box=nodes.get(d.id);if(box&&showing==='talk')following(()=>{box.querySelector('.words').textContent=item.text;});});
  mine('trouble',d=>{talk.trouble=d.trouble;if(showing==='talk')drawTrouble(d.trouble);});
  mine('hint',d=>{talk.hint=d.hint;if(showing==='talk')drawHint(d.hint);});
  mine('ended',d=>{talk.on=false;closeMic(talk.id);
    if(showing==='talk')drawEnded(talk.trouble,talk.id,d.summary,d.kept);drawButton();
    if(!mic&&!starting){events.close();events=null;}});
}

/* ---- the microphone ---- */
/* A short, quiet note, so the room knows Starship heard its name. */
function tone(){
  const c=mic.context,o=c.createOscillator(),g=c.createGain(),t=c.currentTime;o.frequency.value=587;
  g.gain.setValueAtTime(0,t);g.gain.linearRampToValueAtTime(.05,t+.02);g.gain.exponentialRampToValueAtTime(.0001,t+.35);
  o.connect(g);g.connect(c.destination);o.start(t);o.stop(t+.4);
}
/* With an id, only the microphone of that conversation: the next one may be opening already. */
function closeMic(id){
  if(!mic||(id&&mic.id!==id))return;const m=mic;mic=null;
  m.stream.getTracks().forEach(t=>t.stop());m.context.close().catch(()=>{});drawButton();
}
/* Sends the sound in order, whatever gathered while the last part was on its way at once. */
async function pump(m){
  if(m.sending||!m.id)return;m.sending=true;
  while(m===mic&&m.parts.length){
    const parts=m.parts.splice(0,100);let r=null;
    try{r=await fetch('/api/freestyle/audio?id='+encodeURIComponent(m.id),{method:'POST',credentials:'same-origin',
      headers:{'Content-Type':'application/octet-stream','X-FM-CSRF':CSRF},body:new Blob(parts)});await r.text();}catch(e){}
    if(r&&r.status===409){closeMic();break;}
    if(!r||!r.ok){m.parts=parts.concat(m.parts).slice(-300);await new Promise(go=>setTimeout(go,500));}
  }
  m.sending=false;
}
async function openMic(){
  if(!navigator.mediaDevices||!window.AudioWorkletNode)throw new Error('This browser cannot open a microphone here.');
  let stream;
  try{stream=await navigator.mediaDevices.getUserMedia({audio:{channelCount:1,echoCancellation:false,noiseSuppression:false,autoGainControl:true}});}
  catch(e){throw new Error(/^NotFound/.test(e.name)?'No microphone was found.':
    'The browser did not open the microphone. Allow it for this page (beside the address, or in System Settings, Privacy, Microphone), then press Freestyle again.');}
  const m={stream:stream,parts:[],id:'',sending:false,context:null};
  try{
    m.context=new AudioContext({sampleRate:16000});await m.context.audioWorklet.addModule('/freestyle-ears.js');await m.context.resume();
    const ears=new AudioWorkletNode(m.context,'ears',{numberOfOutputs:0});
    ears.port.onmessage=e=>{m.parts.push(e.data);if(m.parts.length>300)m.parts.shift();pump(m);};
    m.context.createMediaStreamSource(stream).connect(ears);
  }catch(e){stream.getTracks().forEach(t=>t.stop());throw new Error('The microphone opened, but this browser could not read its sound.');}
  stream.getTracks()[0].addEventListener('ended',()=>{if(mic===m)ask({do:'stop'});});
  return m;
}
async function begin(){
  if(starting)return;
  starting=true;openView();drawButton();
  try{
    await look();
    if(!about||!about.ready){await drawHome(about?'':'Starship could not be reached; try again.',true);return;}
    showing='starting';log.replaceChildren(el('p','fs-note','Opening the microphone. Your browser may ask first.'));
    mic=await openMic();drawButton();
    const a=await ask({do:'start',rate:mic.context.sampleRate});
    if(!a.ok){closeMic();await drawHome(a.said,true);return;}
    mic.id=a.id;pump(mic);follow();
  }catch(e){closeMic();await drawHome(e.message,true);}
  finally{starting=false;drawButton();}
}
button.addEventListener('click',()=>{if(on()||mic){closeMic();ask({do:'stop'});}else begin();});
/* A page that closes takes its microphone with it, so the conversation ends and is saved. */
window.addEventListener('pagehide',()=>{if(mic){closeMic();ask({do:'stop'},true);}});

$('fsHide').addEventListener('click',()=>{closeView();button.focus();});
$('fsShow').addEventListener('click',()=>{openView();if(talk)drawTalk();});
$('tabs').addEventListener('click',e=>{if(e.target.closest('.tab'))closeView();});
$('fsEarlier').addEventListener('click',()=>{$('settingsClose').click();openView();if(!on())drawHome();else drawTalk();});
$('fsTone').checked=pref('fm-freestyle-tone')!=='0';
$('fsTone').addEventListener('change',()=>pref('fm-freestyle-tone',$('fsTone').checked));
/* While the view covers the page, the page's own keys must not press what is under it. */
window.addEventListener('keydown',e=>{
  if(!isOpen()||!$('settings').hidden||!$('keysSheet').hidden||!$('tour').hidden||e.metaKey||e.ctrlKey||e.altKey)return;
  if(e.target.closest&&e.target.closest('input,textarea'))return;
  if(e.key==='Escape')closeView();
  if(e.key!=='?')e.stopImmediatePropagation();
},true);
look().then(a=>{if(a&&a.on)follow();});
drawButton();
})();
"""
