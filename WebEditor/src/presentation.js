// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import {schema, headingSlug} from './markdown.js';

const word=/[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)*/gu;
const blockCounts=new WeakMap();

// Counts only change for replaced textblocks. A weak key lets old values
// disappear with the undo history, including when another file is loaded.
function countsFor(node) {
  let counts=blockCounts.get(node);
  if(!counts){
    const text=node.textContent;
    let characters=0;
    for(const character of text)characters++;
    counts={words:text.match(word)?.length||0,characters};
    blockCounts.set(node,counts);
  }
  return counts;
}

export function presentation(doc,query) {
  const headings=[], empty=[], matches=[], anchors=new Map();
  const counts={words:0,characters:0};
  let first=true;
  // Search the original text. Lowercasing can change UTF-16 offsets, which
  // makes the selection land on the wrong characters or outside the document.
  const pattern=query?new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g,'\\$&'),'giu'):null;
  doc.descendants((node,pos)=>{
    if(!node.isTextblock)return;
    const block=countsFor(node);
    counts.words+=block.words;
    counts.characters+=block.characters+(first?0:1);
    first=false;
    if(node.type===schema.nodes.heading){
      const title=node.textContent, slug=headingSlug(title);
      let id=slug, suffix=anchors.get(slug)||0;
      while(anchors.has(id))id=`${slug}-${++suffix}`;
      anchors.set(slug,suffix);
      anchors.set(id,0);
      headings.push({id,title:title||'Untitled section',level:node.attrs.level,pos});
    }
    if(node.type===schema.nodes.paragraph && node.content.size===0)empty.push({from:pos,to:pos+node.nodeSize});
    if(pattern){
      const text=node.textBetween(0,node.content.size,'','\uFFFC');
      for(const match of text.matchAll(pattern)){
        const from=pos+1+match.index;
        matches.push({from,to:from+match[0].length});
      }
    }
    return false;
  });
  return {headings,empty,matches,counts};
}
