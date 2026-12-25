export function unsupported(markdown){
  markdown=markdown.replace(/```[\s\S]*?```/g,'').replace(/`+[^`]*`+/g,'').replace(/\\[\s\S]/g,'');
  if(markdown.includes('<!--')) return true;
  const allowed=new Set(['b','strong','i','em','s','del','code','br','u','a','ul','ol','li','p','h1','h2','h3','h4','h5','h6','blockquote','pre','hr','table','thead','tbody','tr','th','td']);
  return [...markdown.matchAll(/<\/?([a-zA-Z][\w-]*)(?:\s|\/?>)/g)].some(m=>!allowed.has(m[1].toLowerCase()));
}
