// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import {Schema, Fragment} from 'prosemirror-model';
import {schema as basicSchema, MarkdownParser, MarkdownSerializer, defaultMarkdownParser, defaultMarkdownSerializer} from 'prosemirror-markdown';
import {tableNodes} from 'prosemirror-tables';
import MarkdownIt from 'markdown-it';

let nodes = basicSchema.spec.nodes.update('doc',{...basicSchema.spec.nodes.get('doc'),attrs:{sourceVersion:{default:0}}}).update('list_item', {
  ...basicSchema.spec.nodes.get('list_item'), attrs: {checked: {default: null}},
  parseDOM: [{tag:'li', getAttrs: el => ({checked: el.dataset.checked === undefined ? null : el.dataset.checked === 'true'})}],
  toDOM: node => ['li', node.attrs.checked === null ? {} : {'data-checked':String(node.attrs.checked),class:'task-item'}, 0]
}).append(tableNodes({tableGroup:'block',cellContent:'paragraph+',cellAttributes:{align:{default:null,getFromDOM:el=>el.style.textAlign || null,setDOMAttr:(value,attrs)=>{if(value)attrs.style=`text-align:${value}`;}}}})).append({
  raw_block: {group:'block',atom:true,attrs:{source:{default:''},kind:{default:'Markdown'}},selectable:true,
    toDOM:node=>['section',{class:'preserved-block',contenteditable:'false','aria-label':`${node.attrs.kind} block`},['div',{class:'preserved-label'},node.attrs.kind],['pre',node.attrs.source]]},
  raw_inline: {group:'inline',inline:true,atom:true,attrs:{source:{default:''}},
    toDOM:node=>['code',{class:'raw-inline',contenteditable:'false'},node.attrs.source]}
});
const marks = basicSchema.spec.marks.addBefore('code','strike',{parseDOM:[{tag:'s'},{tag:'del'},{tag:'strike'}],toDOM:()=>['s',0]});
export const schema = new Schema({nodes,marks});
const tokenizer = new MarkdownIt({html:true,linkify:true,breaks:false,typographer:false});
// Keep metadata exactly as written; it is not a thematic break followed by a heading.
tokenizer.block.ruler.before('hr','frontmatter',(state,startLine,endLine,silent)=>{
  if(startLine!==0 || state.src.slice(state.bMarks[startLine],state.eMarks[startLine]).trim()!=='---')return false;
  let end=startLine+1;
  for(;end<endLine;end++) if(/^(---|\.\.\.)\s*$/.test(state.src.slice(state.bMarks[end],state.eMarks[end]))) break;
  if(end>=endLine)return false;
  if(silent)return true;
  const token=state.push('preserved_block','',0);token.block=true;token.map=[startLine,end+1];token.content=state.src.slice(state.bMarks[startLine],state.eMarks[end]);token.meta={kind:'Front matter'};state.line=end+1;return true;
});
// Unsupported footnote and wiki-link notation stays verbatim even when its paragraph is edited.
tokenizer.inline.ruler.before('link','preserved_inline',(state,silent)=>{
  const match=state.src.slice(state.pos).match(/^(\[\^[^\]\s]+\]|\[\[[^\]\n]+\]\])/);
  if(!match)return false;
  if(!silent){const token=state.push('preserved_inline','',0);token.content=match[0];}
  state.pos+=match[0].length;return true;
});
tokenizer.core.ruler.after('inline','mdview_extensions',state=>{
  const tokens=state.tokens;
  for(let i=0;i<tokens.length;i++) {
    if(tokens[i].type==='list_item_open' && tokens[i+1]?.type==='paragraph_open' && tokens[i+2]?.type==='inline') {
      const inline=tokens[i+2], match=inline.content.match(/^\[([ xX])\]\s+/);
      if(match && inline.children?.[0]?.type==='text') {tokens[i].meta={...(tokens[i].meta||{}),checked:match[1]!==' '};inline.children[0].content=inline.children[0].content.slice(match[0].length);inline.content=inline.content.slice(match[0].length);}
    }
    if(tokens[i].type==='th_open'||tokens[i].type==='td_open') {
      const p=new state.Token('paragraph_open','p',1);tokens.splice(++i,0,p);
    } else if(tokens[i].type==='th_close'||tokens[i].type==='td_close') {
      const p=new state.Token('paragraph_close','p',-1);tokens.splice(i++,0,p);
    }
  }
});
const parser = new MarkdownParser(schema,tokenizer,{
  ...defaultMarkdownParser.tokens,
  list_item:{block:'list_item',getAttrs:t=>({checked:t.meta?.checked??null})},
  s:{mark:'strike'},table:{block:'table'},thead:{ignore:true},tbody:{ignore:true},tr:{block:'table_row'},
  th:{block:'table_header',getAttrs:t=>({align:t.attrGet('style')?.replace('text-align:','')||null})},
  td:{block:'table_cell',getAttrs:t=>({align:t.attrGet('style')?.replace('text-align:','')||null})},
  html_block:{node:'raw_block',getAttrs:t=>({source:t.content.replace(/\n$/,''),kind:'HTML'})},
  preserved_block:{node:'raw_block',getAttrs:t=>({source:t.content,kind:t.meta?.kind||'Markdown'})},
  html_inline:{node:'raw_inline',getAttrs:t=>({source:t.content})},
  preserved_inline:{node:'raw_inline',getAttrs:t=>({source:t.content})}
});
// <br> is a line break; all other HTML remains inert and is round-tripped verbatim.
parser.tokenHandlers.html_inline=(state,token)=>{if(/^<br\s*\/?\s*>$/i.test(token.content))state.addNode(schema.nodes.hard_break,null);else state.addNode(schema.nodes.raw_inline,{source:token.content});};

export const serializer = new MarkdownSerializer({
  ...defaultMarkdownSerializer.nodes,
  bullet_list(state,node){state.renderList(node,'  ',()=>'- ');},
  list_item(state,node){if(node.attrs.checked!==null)state.write(node.attrs.checked?'[x] ':'[ ] ');state.renderContent(node);},
  code_block(state,node){const ticks=node.textContent.match(/`+/g)||[];const fence='`'.repeat(Math.max(3,...ticks.map(s=>s.length+1)));state.write(fence+(node.attrs.params||'')+'\n');state.text(node.textContent,false);state.write('\n'+fence);state.closeBlock(node);},
  raw_block(state,node){state.write(node.attrs.source);state.closeBlock(node);},
  raw_inline(state,node){state.write(node.attrs.source);},
  table(state,node){
    const rows=[];node.forEach(row=>{const cells=[];row.forEach(cell=>{cells.push(serializer.serialize(cell).trim().replace(/\n+/g,'<br>').replace(/(?<!\\)\|/g,'\\|'));});rows.push(cells);});
    if(!rows.length)return;
    const cols=rows[0].length;
    const alignment=Array.from({length:cols},(_,i)=>{const align=node.firstChild.child(i).attrs.align;return align==='center'?':---:':align==='right'?'---:':align==='left'?':---':'---';});
    state.write('| '+rows[0].join(' | ')+' |\n');state.write('| '+alignment.join(' | ')+' |');
    for(const row of rows.slice(1))state.write('\n| '+row.join(' | ')+' |');state.closeBlock(node);
  }
},{...defaultMarkdownSerializer.marks,strike:{open:'~~',close:'~~',mixable:true,expelEnclosingWhitespace:true}});

// GitHub-style heading anchors: lowercase, punctuation removed, each space a hyphen.
// Documents written for GitHub keep their `#section` links working in mdview.
export function headingSlug(text) {
  const slug=String(text).toLowerCase().replace(/[^\p{L}\p{N}\p{M}\s_-]/gu,'').trim().replace(/\s/g,'-');
  return slug||'section';
}
export function parseMarkdown(source) {
  const normalized=source.replace(/\r\n?/g,'\n');
  const doc=parser.parse(normalized);
  const tokens=tokenizer.parse(normalized,{}), groups=[];
  let depth=0;
  for(const token of tokens) {
    if(depth===0 && token.map && token.type!=='inline')groups.push(token.map);
    depth+=token.nesting;
  }
  const lines=normalized.split('\n'), content=[], originals=new Map();let previousEnd=0;
  if(groups.length===0 && normalized.trim()){const raw=schema.nodes.raw_block.create({source:normalized.trimEnd(),kind:'Reference definitions'});const preserved=schema.nodes.doc.create(null,[raw,schema.nodes.paragraph.create()]);return {doc:preserved,originals,source,originalDoc:preserved};}
  if(groups.length===doc.childCount) {
    doc.forEach((node,offset,index)=>{
      const [start,end]=groups[index];
      const gap=lines.slice(previousEnd,start).join('\n');
      if(gap.trim())content.push(schema.nodes.raw_block.create({source:gap.trimEnd(),kind:'Reference definitions'}));
      const raw=lines.slice(start,end).join('\n').replace(/\n+$/,'');
      originals.set(node,raw);content.push(node);previousEnd=end;
    });
    const tail=lines.slice(previousEnd).join('\n');
    if(tail.trim())content.push(schema.nodes.raw_block.create({source:tail.trimEnd(),kind:'Reference definitions'}));
  } else doc.forEach(node=>content.push(node));
  const parsed=schema.nodes.doc.create(null,Fragment.fromArray(content));
  return {doc:parsed,originals,source,originalDoc:parsed};
}
export function serializeMarkdown(doc, context) {
  if(context?.originalDoc.eq(doc))return context.source;
  const blocks=[];
  doc.forEach(node=>{
    const raw=context?.originals.get(node);
    blocks.push(raw!==undefined?raw:serializer.serialize(schema.nodes.doc.create(null,node)));
  });
  const output=blocks.join('\n\n')+'\n';
  return context?.source.includes('\r\n')?output.replace(/\n/g,'\r\n'):output;
}
