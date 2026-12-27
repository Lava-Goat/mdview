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
  // Keep the source ranges from the same parse that builds the document.
  // Inserting two tokens per table cell by splicing the input is quadratic.
  const tokens=state.tokens, expanded=[];
  for(let i=0;i<tokens.length;i++) {
    const token=tokens[i];
    if(token.level===0 && token.map && token.type!=='inline')state.env.groups?.push(token.map);
    if(tokens[i].type==='list_item_open' && tokens[i+1]?.type==='paragraph_open' && tokens[i+2]?.type==='inline') {
      const inline=tokens[i+2], match=inline.content.match(/^\[([ xX])\]\s+/);
      if(match && inline.children?.[0]?.type==='text') {tokens[i].meta={...(tokens[i].meta||{}),checked:match[1]!==' '};inline.children[0].content=inline.children[0].content.slice(match[0].length);inline.content=inline.content.slice(match[0].length);}
    }
    if(token.type==='th_close'||token.type==='td_close')expanded.push(new state.Token('paragraph_close','p',-1));
    expanded.push(token);
    if(token.type==='th_open'||token.type==='td_open')expanded.push(new state.Token('paragraph_open','p',1));
  }
  state.tokens=expanded;
});
// An image's alternative text may span any number of formatted inline tokens.
function imageAlt(tokens) {
  return tokens.map(t=>t.children?imageAlt(t.children):t.type==='softbreak'||t.type==='hardbreak'?' ':t.content).join('');
}
const parser = new MarkdownParser(schema,tokenizer,{
  ...defaultMarkdownParser.tokens,
  image:{node:'image',getAttrs:t=>({src:t.attrGet('src'),title:t.attrGet('title')||null,alt:imageAlt(t.children)||null})},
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
  // An initial --- divider can otherwise turn everything up to the next one into front matter.
  horizontal_rule(state,node){state.write('***');state.closeBlock(node);},
  code_block(state,node){
    const info=node.attrs.params||'', text=node.textContent, tilde=info.includes('`');
    let length=3;
    for(const match of text.matchAll(tilde?/~+/g:/`+/g))length=Math.max(length,match[0].length+1);
    const fence=(tilde?'~':'`').repeat(length);
    // Write the closing fence at a fresh line so the serializer supplies list/quote indentation.
    state.write(fence+info+'\n');state.text(text,false);state.write('\n');state.write(fence);state.closeBlock(node);
  },
  raw_block(state,node){state.text(node.attrs.source,false);state.closeBlock(node);},
  raw_inline(state,node){state.write(node.attrs.source);},
  table(state,node){
    const rows=[];node.forEach(row=>{const cells=[];row.forEach(cell=>{cells.push(cellSerializer.serialize(cell).trim().replace(/\n+/g,'<br>').replace(/\|/g,'\\|'));});rows.push(cells);});
    if(!rows.length)return;
    const cols=rows[0].length;
    const alignment=Array.from({length:cols},(_,i)=>{const align=node.firstChild.child(i).attrs.align;return align==='center'?':---:':align==='right'?'---:':align==='left'?':---':'---';});
    state.write('| '+rows[0].join(' | ')+' |\n');state.write('| '+alignment.join(' | ')+' |');
    for(const row of rows.slice(1)){state.write('\n');state.write('| '+row.join(' | ')+' |');}state.closeBlock(node);
  }
},{...defaultMarkdownSerializer.marks,strike:{open:'~~',close:'~~',mixable:true,expelEnclosingWhitespace:true}});
// A normal Markdown hard break would leave a backslash escaping the <br> in a table.
const cellSerializer=new MarkdownSerializer({...serializer.nodes,hard_break:state=>state.write('<br>')},serializer.marks);

// GitHub-style heading anchors: lowercase, punctuation removed, each space a hyphen.
// Documents written for GitHub keep their `#section` links working in mdview.
export function headingSlug(text) {
  const slug=String(text).toLowerCase().replace(/[^\p{L}\p{N}\p{M}\s_-]/gu,'').trim().replace(/\s/g,'-');
  return slug||'section';
}
export function parseMarkdown(source, originals=new WeakMap()) {
  const normalized=source.replace(/\r\n?/g,'\n');
  const groups=[],doc=parser.parse(normalized,{groups});
  const lines=normalized.split('\n'), content=[];let previousEnd=0;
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
    let raw=context?.originals.get(node);
    if(raw===undefined){
      raw=serializer.serialize(schema.nodes.doc.create(null,node));
      // ProseMirror nodes are immutable. Reuse unchanged blocks on subsequent edits.
      context?.originals.set(node,raw);
    }
    blocks.push(raw);
  });
  const output=blocks.join('\n\n')+'\n';
  const newline=context?.source.match(/\r\n?|\n/)?.[0];
  return newline && newline!=='\n'?output.replace(/\n/g,newline):output;
}
