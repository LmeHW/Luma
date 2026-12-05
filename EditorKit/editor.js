import { Editor } from '@tiptap/core';
import StarterKit from '@tiptap/starter-kit';
import { Markdown } from '@tiptap/markdown';
import TaskList from '@tiptap/extension-task-list';
import TaskItem from '@tiptap/extension-task-item';
import { TableKit } from '@tiptap/extension-table';
import Image from '@tiptap/extension-image';
const post = body => window.webkit?.messageHandlers.lumaEditor.postMessage(body);
let raw = '', blocked = false, changing = false;
const editor = new Editor({
  element: document.querySelector('#editor'),
  extensions: [StarterKit.configure({link:{openOnClick:false}}), Markdown, TaskList, TaskItem.configure({nested:true}), TableKit, Image.configure({allowBase64:false})],
  content:'', contentType:'markdown', autofocus:false,
  editorProps:{ attributes:{'aria-label':'任务正文，所见即所得编辑','role':'textbox','aria-multiline':'true'},
    handlePaste(view,event){
      const data=event.clipboardData;
      if(data && !data.getData('text/html') && data.getData('text/plain')){
        const text=data.getData('text/plain');
        if(!text.includes('\n') && !/(\*\*|__|`|^#{1,6} |^[-*+] |\[[^\]]+\]\()/.test(text)) return false;
        event.preventDefault(); editor.commands.insertContent(text,{contentType:'markdown'}); return true;
      }
      return false;
    },
    handleDrop(){ return true; },
    handleKeyDown(view,event){
      if(event.key==='Escape'){
        post({type:'escape'});
        return true;
      }
      return false;
    }
  },
  onUpdate(){ if(!changing&&!blocked){raw=editor.getMarkdown();post({type:'change',markdown:raw});} },
});
function unsupported(markdown){
  markdown=markdown.replace(/```[\s\S]*?```/g,'').replace(/`+[^`]*`+/g,'').replace(/\\[\s\S]/g,'');
  if(markdown.includes('<!--')) return true;
  const allowed=new Set(['b','strong','i','em','s','del','code','br','u','a','ul','ol','li','p']);
  return [...markdown.matchAll(/<\/?([a-zA-Z][\w-]*)(?:\s|\/?>)/g)].some(m=>!allowed.has(m[1].toLowerCase()));
}
window.luma={
 setState(state){
   document.documentElement.dataset.theme=state.dark?'dark':'light';
   if(state.markdown!==raw){
     changing=true;raw=state.markdown;blocked=unsupported(raw);
     document.querySelector('#unsupported').hidden=!blocked;
     document.querySelector('#editor').hidden=blocked;
     document.querySelector('#source').hidden=!blocked;
     document.querySelector('#source').textContent=blocked?raw:'';
     if(!blocked) editor.commands.setContent(raw,{contentType:'markdown',emitUpdate:false});
     changing=false;
   }
   editor.setEditable(state.editable&&!blocked,false);

 },
 getMarkdown(){return raw;}
};
const actions={paragraph:()=>editor.chain().focus().setParagraph().run(),h1:()=>editor.chain().focus().toggleHeading({level:1}).run(),h2:()=>editor.chain().focus().toggleHeading({level:2}).run(),bold:()=>editor.chain().focus().toggleBold().run(),italic:()=>editor.chain().focus().toggleItalic().run(),list:()=>editor.chain().focus().toggleBulletList().run(),task:()=>editor.chain().focus().toggleTaskList().run(),code:()=>editor.chain().focus().toggleCodeBlock().run()};
for(const button of document.querySelectorAll('button[data-action]')){
 button.addEventListener('mousedown',e=>e.preventDefault());
 button.addEventListener('click',()=>actions[button.dataset.action]());
}
post({type:'ready'});
