// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import {EditorState, Plugin, PluginKey, TextSelection, AllSelection} from 'prosemirror-state';
import {Slice} from 'prosemirror-model';
import {EditorView, Decoration, DecorationSet} from 'prosemirror-view';
import {keymap} from 'prosemirror-keymap';
import {baseKeymap, toggleMark, setBlockType, wrapIn, chainCommands, exitCode, lift, createParagraphNear} from 'prosemirror-commands';
import {history, undo, redo, undoDepth, redoDepth, closeHistory} from 'prosemirror-history';
import {wrapInList, splitListItem, sinkListItem, liftListItem} from 'prosemirror-schema-list';
import {InputRule, inputRules, wrappingInputRule, textblockTypeInputRule, smartQuotes, emDash, ellipsis} from 'prosemirror-inputrules';
import {tableEditing, goToNextCell, addRowAfter, addColumnAfter, deleteRow, deleteColumn, deleteTable} from 'prosemirror-tables';
import {gapCursor} from 'prosemirror-gapcursor';
import {dropCursor} from 'prosemirror-dropcursor';
import {schema, parseMarkdown, serializeMarkdown, headingSlug} from './markdown.js';

let editable=true, context=parseMarkdown(''), markdown='', baseURL='mdview-file:///', view;
// Each visit to Source mode adds a context so undoing back to an earlier load
// reproduces that exact text. History is finite, so the list is too.
let sourceContexts=[], sourceVersion=0;
const MAX_SOURCE_CONTEXTS=40;
let headings=[], findQuery='', findIndex=-1, findMatches=[];
// Serializing the whole document on every keystroke is wasteful for long files.
// Changes are announced after a short pause; getMarkdown() always serializes on
// demand, so saves and mode switches never see stale text.
let markdownDirty=false, changePending=false, changeTimer=0;
const CHANGE_DELAY=120;
let statusDoc=null, statusCounts={words:0,characters:0}, lastOutline='';
const WORD=/[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)*/gu;
const decorationsKey=new PluginKey('presentation');
const post=(type,values={})=>{window.webkit?.messageHandlers?.mdview?.postMessage({type,...values});};
// A named face selected in the native Fonts panel can differ from its family's
// regular face. Give that exact local face an alias without loading a font file.
const selectedFontStyle=document.createElement('style');
selectedFontStyle.id='mdview-selected-font';
document.head.append(selectedFontStyle);
let selectedFontKey='';
function cssString(value) {
  return '"'+String(value).replace(/[\\"\u0000-\u001f\u007f]/g,character=>'\\'+character.codePointAt(0).toString(16)+' ')+'"';
}
function applyReadingFont(settings) {
  if(!Object.hasOwn(settings,'fontFamily') && !Object.hasOwn(settings,'fontFace'))return;
  const families={serif:'ui-serif, Georgia, serif',sans:'-apple-system, BlinkMacSystemFont, sans-serif',mono:'ui-monospace, SFMono-Regular, Menlo, monospace'};
  const family=settings.fontFamily||'serif';
  const fallback=families[family]||`${cssString(family)}, serif`;
  const face=typeof settings.fontFace==='string'?settings.fontFace:'';
  const displayName=typeof settings.fontDisplayName==='string'?settings.fontDisplayName:'';
  const key=face?JSON.stringify([face,displayName]):'';
  if(key!==selectedFontKey) {
    selectedFontKey=key;
    const names=[...new Set([face,displayName].filter(Boolean))];
    selectedFontStyle.textContent=face?`@font-face{font-family:"mdview-selected-font";src:${names.map(name=>`local(${cssString(name)})`).join(',')};font-weight:normal;font-style:normal;font-display:swap;}`:'';
  }
  document.documentElement.style.setProperty('--body-font',face?`"mdview-selected-font", ${fallback}`:fallback);
}
function safeURL(value, image=false) {
  value=String(value||'').trim();
  if(!value || /[\u0000-\u001f]/.test(value))return '';
  const scheme=value.match(/^([a-z][a-z0-9+.-]*):/i)?.[1]?.toLowerCase();
  if(!scheme)return value;
  if((image?['http','https','file','mdview-file']:['http','https','mailto','file','mdview-file','tel']).includes(scheme))return value;
  if(image && /^data:image\/(png|jpeg|gif|webp);base64,/i.test(value))return value;
  return '';
}
function resolvedImage(src) {
  const safe=safeURL(src,true);if(!safe)return '';
  if(safe.startsWith('file:'))return 'mdview-file://absolute'+new URL(safe).pathname;
  if(safe.startsWith('/'))return 'mdview-file://absolute'+safe;
  try{return new URL(safe,baseURL).href;}catch{return '';}
}
function collectPresentation(doc) {
  const decos=[],counts={};headings=[];findMatches=[];
  doc.descendants((node,pos)=>{
    if(node.type===schema.nodes.heading){const slug=headingSlug(node.textContent);counts[slug]=(counts[slug]||0)+1;const id=counts[slug]===1?slug:`${slug}-${counts[slug]-1}`;headings.push({id,title:node.textContent||'Untitled section',level:node.attrs.level,pos});}
    if(node.type===schema.nodes.paragraph && node.content.size===0)decos.push(Decoration.node(pos,pos+node.nodeSize,{class:'is-empty'}));
    if(findQuery && node.isTextblock){const text=node.textBetween(0,node.content.size,'','￼').toLocaleLowerCase(),query=findQuery.toLocaleLowerCase();let from=0;while((from=text.indexOf(query,from))>=0){findMatches.push({from:pos+1+from,to:pos+1+from+query.length});from+=Math.max(1,query.length);}}
  });
  findMatches.forEach((match,i)=>decos.push(Decoration.inline(match.from,match.to,{class:i===findIndex?'search-match search-current':'search-match'})));
  return DecorationSet.create(doc,decos);
}
function markActive(type) {
  const {from,to,empty,$from}=view.state.selection;
  return empty?!!type.isInSet(view.state.storedMarks||$from.marks()):view.state.doc.rangeHasMark(from,to,type);
}
function notifySelection() {
  const state=view.state,$from=state.selection.$from;let block=$from.parent.type.name;const attrs=$from.parent.attrs;const list=[];
  for(let d=$from.depth;d>0;d--)list.push($from.node(d).type.name);
  post('selection',{bold:markActive(schema.marks.strong),italic:markActive(schema.marks.em),strike:markActive(schema.marks.strike),code:markActive(schema.marks.code),link:markActive(schema.marks.link),block,level:attrs.level||0,bulletList:list.includes('bullet_list'),orderedList:list.includes('ordered_list'),blockquote:list.includes('blockquote'),table:list.includes('table'),empty:state.selection.empty});
  if(state.doc!==statusDoc){statusDoc=state.doc;const text=state.doc.textBetween(0,state.doc.content.size,' ');statusCounts={words:(text.match(WORD)||[]).length,characters:Array.from(text).length};}
  post('status',{...statusCounts,canUndo:undoDepth(state)>0,canRedo:redoDepth(state)>0,matches:findMatches.length,matchIndex:findIndex+1});
}
function notifyDocument(force=false) {
  const outline=headings.map(({id,title,level})=>({id,title,level})),key=JSON.stringify(outline);
  if(!force && key===lastOutline)return;
  lastOutline=key;post('outline',{headings:outline});
}
function currentMarkdown() {
  if(markdownDirty) {
    const doc=view.state.doc;let exact=null;
    for(let i=sourceContexts.length-1;i>=0;i--)if(sourceContexts[i].originalDoc.eq(doc)){exact=sourceContexts[i];break;}
    markdown=exact?exact.source:serializeMarkdown(doc,context);
    markdownDirty=false;
  }
  return markdown;
}
function flushChange() {
  changeTimer=0;
  if(!changePending)return;
  changePending=false;
  post('change',{markdown:currentMarkdown()});
}
function dispatchTransaction(tr) {
  view.updateState(view.state.apply(tr));
  if(tr.docChanged && !tr.getMeta('externalLoad')) {
    markdownDirty=true;changePending=true;
    if(!changeTimer)changeTimer=setTimeout(flushChange,CHANGE_DELAY);
    notifyDocument();
  }
  notifySelection();
}
function taskNodeView(node,getPos) {
  const dom=document.createElement('li'),contentDOM=document.createElement('div'),checkbox=document.createElement('input');contentDOM.className='task-content';checkbox.type='checkbox';checkbox.className='task-checkbox';checkbox.setAttribute('aria-label','Completed');
  const update=n=>{if(n.type!==schema.nodes.list_item)return false;node=n;const task=node.attrs.checked!==null;dom.className=task?'task-item':'';dom.toggleAttribute('data-checked',task);if(task)dom.dataset.checked=String(node.attrs.checked);checkbox.hidden=!task;checkbox.checked=!!node.attrs.checked;checkbox.disabled=!editable;return true;};
  checkbox.addEventListener('mousedown',e=>e.preventDefault());checkbox.addEventListener('click',e=>{if(!editable){e.preventDefault();return;}view.dispatch(view.state.tr.setNodeMarkup(getPos(),undefined,{...node.attrs,checked:!node.attrs.checked}));view.focus();});
  dom.append(checkbox,contentDOM);update(node);return {dom,contentDOM,update,stopEvent:e=>e.target===checkbox,ignoreMutation:m=>m.target===checkbox||m.type==='attributes'};
}
function imageNodeView(node) {
  const dom=document.createElement('span'),img=document.createElement('img'),error=document.createElement('span');dom.className='image-container';error.className='image-error';error.hidden=true;dom.append(img,error);
  const update=n=>{if(n.type!==schema.nodes.image)return false;node=n;const src=resolvedImage(node.attrs.src);img.alt=node.attrs.alt||'';img.title=node.attrs.title||'';error.textContent=node.attrs.alt?`Image: ${node.attrs.alt}`:'Image could not be loaded';img.hidden=false;error.hidden=true;img.src=src;img.dataset.originalSrc=node.attrs.src;return true;};
  img.addEventListener('error',()=>{img.hidden=true;error.hidden=false;});img.addEventListener('load',()=>{img.hidden=false;error.hidden=true;});update(node);return {dom,update,ignoreMutation:()=>true};
}
function listToggle(type) {
  const {$from}=view.state.selection;
  for(let d=$from.depth;d>0;d--)if($from.node(d).type===type)return liftListItem(schema.nodes.list_item)(view.state,view.dispatch,view);
  return wrapInList(type)(view.state,view.dispatch,view);
}
function taskList() {
  const {$from}=view.state.selection;let itemPos=null;
  for(let d=$from.depth;d>0;d--)if($from.node(d).type===schema.nodes.list_item){itemPos=$from.before(d);break;}
  if(itemPos===null){if(!wrapInList(schema.nodes.bullet_list)(view.state,view.dispatch,view))return false;const {$from}=view.state.selection;for(let d=$from.depth;d>0;d--)if($from.node(d).type===schema.nodes.list_item){itemPos=$from.before(d);break;}}
  if(itemPos===null)return false;
  const node=view.state.doc.nodeAt(itemPos);view.dispatch(view.state.tr.setNodeMarkup(itemPos,undefined,{checked:node.attrs.checked===null?false:null}));return true;
}
const splitItem=(state,dispatch)=>{let checked=null;for(let d=state.selection.$from.depth;d>0;d--)if(state.selection.$from.node(d).type===schema.nodes.list_item){checked=state.selection.$from.node(d).attrs.checked===null?null:false;break;}return splitListItem(schema.nodes.list_item,{checked})(state,dispatch);};
const insertBreak=(state,dispatch)=>{if(dispatch)dispatch(state.tr.replaceSelectionWith(schema.nodes.hard_break.create()).scrollIntoView());return true;};
const bindings={
  'Mod-b':toggleMark(schema.marks.strong),'Mod-i':toggleMark(schema.marks.em),'Mod-Shift-x':toggleMark(schema.marks.strike),'Mod-Shift-e':toggleMark(schema.marks.code),
  'Mod-z':undo,'Mod-Shift-z':redo,'Mod-y':redo,'Enter':splitItem,'Shift-Enter':chainCommands(exitCode,insertBreak),'Mod-Enter':chainCommands(exitCode,createParagraphNear),
  'Tab':chainCommands(goToNextCell(1),sinkListItem(schema.nodes.list_item)),'Shift-Tab':chainCommands(goToNextCell(-1),liftListItem(schema.nodes.list_item)),
  'Mod-Shift-7':()=>listToggle(schema.nodes.bullet_list),'Mod-Shift-8':()=>listToggle(schema.nodes.ordered_list),
  'Mod-Shift-9':()=>taskList(),'Mod-Shift-b':wrapIn(schema.nodes.blockquote),'Mod-Alt-0':setBlockType(schema.nodes.paragraph)
};
for(let level=1;level<=6;level++)bindings[`Mod-Alt-${level}`]=setBlockType(schema.nodes.heading,{level});
const rules=[...smartQuotes,emDash,ellipsis,wrappingInputRule(/^\s*>\s$/,schema.nodes.blockquote),wrappingInputRule(/^\s*([-+*])\s$/,schema.nodes.bullet_list),wrappingInputRule(/^(\d+)\.\s$/,schema.nodes.ordered_list,m=>({order:+m[1]}),(m,node)=>node.childCount+node.attrs.order===+m[1]),textblockTypeInputRule(/^(#{1,6})\s$/,schema.nodes.heading,m=>({level:m[1].length})),textblockTypeInputRule(/^```([^\s`]*)\s$/,schema.nodes.code_block,m=>({params:m[1]}))];
// Markdown-style shortcuts never fire inside code, where the literal characters are the point.
function inlineRule(pattern, mark) {return new InputRule(pattern,(state,match,start,end)=>{const text=match[1];return state.tr.insertText(text,start,end).addMark(start,start+text.length,mark.create()).removeStoredMark(mark);},{inCodeMark:false});}
rules.push(inlineRule(/\*\*([^*]+)\*\*$/,schema.marks.strong),inlineRule(/(?<!\*)\*([^*]+)\*$/,schema.marks.em),inlineRule(/~~([^~]+)~~$/,schema.marks.strike),inlineRule(/`([^`]+)`$/,schema.marks.code));
rules.push(new InputRule(/^\[([ xX])\]\s$/,(state,match,start,end)=>{for(let d=state.selection.$from.depth;d>0;d--)if(state.selection.$from.node(d).type===schema.nodes.list_item)return state.tr.delete(start,end).setNodeMarkup(state.selection.$from.before(d),undefined,{checked:match[1]!==' '});return null;}));
function inCode(state) {const {$from}=state.selection;return $from.parent.type.spec.code||$from.marks().some(m=>m.type.spec.code);}
function plugins() {return [inputRules({rules}),keymap(bindings),keymap(baseKeymap),history(),gapCursor(),dropCursor({color:'#5a8ff0'}),tableEditing(),new Plugin({key:decorationsKey,state:{init:(_,state)=>collectPresentation(state.doc),apply:(tr,old,oldState,newState)=>tr.docChanged||tr.getMeta(decorationsKey)?collectPresentation(newState.doc):old},props:{decorations:state=>decorationsKey.getState(state)}})];}
view=new EditorView(document.getElementById('editor'),{
  state:EditorState.create({schema,doc:context.doc,plugins:plugins()}),dispatchTransaction,editable:()=>editable,attributes:{'aria-label':'Markdown document','spellcheck':'true'},
  nodeViews:{list_item:(node,v,getPos)=>taskNodeView(node,getPos),image:node=>imageNodeView(node)},
  handleDOMEvents:{
    // Decide what a link click does here, on the click event itself, so WebKit never
    // also navigates. In Preview a click opens the link; while editing, Command-click does.
    click(view,event){
      const anchor=event.target instanceof Element?event.target.closest('a[href]'):null;
      if(!anchor||!view.dom.contains(anchor))return false;
      event.preventDefault();
      if(!editable||event.metaKey){const href=safeURL(anchor.getAttribute('href'));if(href.startsWith('#'))window.mdview.scrollToHeading(decodeURIComponent(href.slice(1)));else if(href)post('openLink',{url:href});}
      return true;
    }
  },
  handlePaste(view,event){if(!editable||inCode(view.state))return false;const data=event.clipboardData,text=data?.getData('text/plain');if(!text || data.types.includes('text/html'))return false;if(/(^|\n)(#{1,6} |[-*+] |\d+\. |```|> )/.test(text)){const parsed=parseMarkdown(text).doc;view.dispatch(view.state.tr.replaceSelection(new Slice(parsed.content,0,0)).scrollIntoView());return true;}return false;}
});
function run(command){const ok=command(view.state,view.dispatch,view);view.focus();notifySelection();return ok;}
function command(name,payload={}) {
  if(name==='undo')return run(undo);if(name==='redo')return run(redo);
  if(name==='findNext')return findNext(1);if(name==='findPrevious')return findNext(-1);
  if(!editable)return false;
  const marks={bold:'strong',italic:'em',strike:'strike',code:'code'};
  if(marks[name])return run(toggleMark(schema.marks[marks[name]]));
  if(name==='heading')return run(setBlockType(schema.nodes.heading,{level:Math.min(6,Math.max(1,Number(payload.level)||1))}));
  if(name==='paragraph')return run(setBlockType(schema.nodes.paragraph));
  if(name==='bulletList'){const result=listToggle(schema.nodes.bullet_list);view.focus();return result;}
  if(name==='orderedList'){const result=listToggle(schema.nodes.ordered_list);view.focus();return result;}
  if(name==='taskList'){const result=taskList();view.focus();return result;}
  if(name==='blockquote'){for(let d=view.state.selection.$from.depth;d>0;d--)if(view.state.selection.$from.node(d).type===schema.nodes.blockquote)return run(lift);return run(wrapIn(schema.nodes.blockquote));}
  if(name==='codeBlock')return run(setBlockType(schema.nodes.code_block,{params:payload.language||''}));
  if(name==='horizontalRule'){view.dispatch(view.state.tr.replaceSelectionWith(schema.nodes.horizontal_rule.create()).scrollIntoView());view.focus();return true;}
  if(name==='link'){
    const href=safeURL(payload.href);if(!href)return false;const {from,to,empty}=view.state.selection,tr=view.state.tr;
    if(empty){const text=payload.text||href;tr.insertText(text,from);tr.addMark(from,from+text.length,schema.marks.link.create({href}));}else tr.addMark(from,to,schema.marks.link.create({href}));view.dispatch(tr.scrollIntoView());view.focus();return true;
  }
  if(name==='removeLink'){view.dispatch(view.state.tr.removeMark(view.state.selection.from,view.state.selection.to,schema.marks.link));return true;}
  if(name==='image'){if(!safeURL(payload.src,true))return false;view.dispatch(view.state.tr.replaceSelectionWith(schema.nodes.image.create({src:payload.src,alt:payload.alt||'',title:payload.title||null})).scrollIntoView());view.focus();return true;}
  if(name==='table'){const rows=[];for(let r=0;r<3;r++){const cells=[];for(let c=0;c<3;c++)cells.push((r===0?schema.nodes.table_header:schema.nodes.table_cell).create(null,schema.nodes.paragraph.create(null,r===0?schema.text(`Column ${c+1}`):null)));rows.push(schema.nodes.table_row.create(null,cells));}view.dispatch(view.state.tr.replaceSelectionWith(schema.nodes.table.create(null,rows)).scrollIntoView());view.focus();return true;}
  const tableCommands={addRow:addRowAfter,addColumn:addColumnAfter,deleteRow,deleteColumn,deleteTable};if(tableCommands[name])return run(tableCommands[name]);
  return false;
}
function findNext(direction=1) {
  if(!findMatches.length){notifySelection();return 0;}findIndex=(findIndex+direction+findMatches.length)%findMatches.length;
  const match=findMatches[findIndex];view.dispatch(view.state.tr.setSelection(TextSelection.create(view.state.doc,match.from,match.to)).setMeta(decorationsKey,true).scrollIntoView());return findMatches.length;
}
// If the parser ever rejects a document, show its text verbatim rather than nothing.
// The original bytes still round-trip because the document is unchanged.
function fallbackDocument(source) {
  const raw=schema.nodes.raw_block.create({source:source.replace(/\r\n?/g,'\n').trimEnd(),kind:'Markdown'});
  const doc=schema.nodes.doc.create(null,[raw,schema.nodes.paragraph.create()]);
  return {doc,originals:new Map(),source,originalDoc:doc};
}
window.mdview={
  load(value){
    const next=typeof value==='string'?{markdown:value}:value,source=String(next.markdown??'');
    let parsed;
    try{parsed=parseMarkdown(source);}catch(error){parsed=fallbackDocument(source);post('error',{message:String(error?.message||error)});}
    baseURL=next.baseURL||baseURL;findIndex=-1;
    if(changeTimer){clearTimeout(changeTimer);changeTimer=0;}
    changePending=false;
    if(next.preserveHistory){
      const previousSource=currentMarkdown();
      parsed.doc=schema.nodes.doc.create({sourceVersion:++sourceVersion},parsed.doc.content);parsed.originalDoc=parsed.doc;
      sourceContexts.push({originalDoc:view.state.doc,source:previousSource});
      for(const [node,raw] of context.originals)if(!parsed.originals.has(node))parsed.originals.set(node,raw);
      context=parsed;markdown=source;sourceContexts.push(parsed);
      if(sourceContexts.length>MAX_SOURCE_CONTEXTS)sourceContexts.splice(0,sourceContexts.length-MAX_SOURCE_CONTEXTS);
      view.dispatch(closeHistory(view.state.tr.replaceWith(0,view.state.doc.content.size,parsed.doc.content).setDocAttribute('sourceVersion',sourceVersion).setMeta('externalLoad',true)));
      view.dispatch(closeHistory(view.state.tr));
    }else{sourceVersion=0;context=parsed;markdown=source;sourceContexts=[parsed];view.updateState(EditorState.create({schema,doc:context.doc,plugins:plugins()}));}
    markdownDirty=false;
    notifyDocument(true);notifySelection();return true;
  },
  getMarkdown:()=>currentMarkdown(),
  setBaseURL(url){baseURL=String(url||'mdview-file:///');view.dom.querySelectorAll('img[data-original-src]').forEach(img=>{img.src=resolvedImage(img.dataset.originalSrc);});return true;},
  command,
  setMode(mode){editable=mode==='edit';view.setProps({editable:()=>editable});document.documentElement.dataset.mode=editable?'edit':'read';view.dom.querySelectorAll('.task-checkbox').forEach(el=>el.disabled=!editable);if(editable)view.focus();notifySelection();},
  setAppearance(settings={}){const root=document.documentElement;applyReadingFont(settings);if(settings.fontSize)root.style.setProperty('--font-size',`${Math.min(144,Math.max(6,Number(settings.fontSize)))}px`);if(settings.lineHeight)root.style.setProperty('--line-height',String(Math.min(2.4,Math.max(1.2,Number(settings.lineHeight)))));if(settings.contentWidth)root.style.setProperty('--content-width',`${Math.min(1200,Math.max(440,Number(settings.contentWidth)))}px`);root.dataset.theme=settings.theme||'system';return true;},
  find(text){findQuery=String(text||'');findIndex=-1;view.dispatch(view.state.tr.setMeta(decorationsKey,true));if(findMatches.length)findNext(1);else notifySelection();return findMatches.length;},
  scrollToHeading(id){const heading=headings.find(h=>h.id===id);if(!heading)return false;const dom=view.nodeDOM(heading.pos);if(!(dom instanceof Element))return false;dom.scrollIntoView({behavior:'smooth',block:'start'});return true;},
  focus(){view.focus();},
  selectAll(){view.dispatch(view.state.tr.setSelection(new AllSelection(view.state.doc)));view.focus();},
  selectedText(){return view.state.doc.textBetween(view.state.selection.from,view.state.selection.to,'\n');}
};
post('ready');notifyDocument(true);notifySelection();
