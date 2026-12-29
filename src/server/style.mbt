///|
/// The rest of the page: the script, once the endpoint literal is closed.
fn site_tail() -> String {
  let tail =
    #|';
    #|(function(){
    #|  var play=document.getElementById("play");
    #|  var q=document.getElementById("q");
    #|  var vars=document.getElementById("vars");
    #|  var mirror=document.getElementById("mirror");
    #|  var out=document.getElementById("out");
    #|  var state=document.getElementById("state");
    #|  var crumb=document.getElementById("crumb");
    #|  var doc=document.getElementById("doc");
    #|  var types=document.getElementById("types");
    #|  document.getElementById("url").textContent=ENDPOINT;
    #|
    #|  function esc(t){
    #|    return String(t).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;");
    #|  }
    #|
    #|  // ---------- the document, painted behind the textarea ----------
    #|  // A textarea cannot hold markup, so the same text is drawn in a div behind
    #|  // it; the textarea keeps the caret, the selection and the undo stack.
    #|  function paint(text){
    #|    var res="",i=0,n=text.length,j,c;
    #|    while(i<n){
    #|      c=text[i];
    #|      if(c==='"'){
    #|        j=i+1;
    #|        while(j<n){ if(text[j]==="\\"){j+=2}else if(text[j]==='"'){j++;break}else{j++} }
    #|        res+='<span class="s">'+esc(text.slice(i,j))+"</span>"; i=j; continue;
    #|      }
    #|      if(c==="#"){
    #|        j=i; while(j<n&&text[j]!=="\n")j++;
    #|        res+='<span class="c">'+esc(text.slice(i,j))+"</span>"; i=j; continue;
    #|      }
    #|      if(/[A-Za-z_]/.test(c)){
    #|        j=i; while(j<n&&/[A-Za-z0-9_]/.test(text[j]))j++;
    #|        var w=text.slice(i,j);
    #|        res+='<span class="f" data-f="'+esc(w)+'">'+esc(w)+"</span>"; i=j; continue;
    #|      }
    #|      if(c==="$"){
    #|        j=i+1; while(j<n&&/[A-Za-z0-9_]/.test(text[j]))j++;
    #|        res+='<span class="v">'+esc(text.slice(i,j))+"</span>"; i=j; continue;
    #|      }
    #|      if(/[0-9]/.test(c)){
    #|        j=i; while(j<n&&/[0-9.eE+-]/.test(text[j]))j++;
    #|        res+='<span class="n">'+esc(text.slice(i,j))+"</span>"; i=j; continue;
    #|      }
    #|      if("{}()[]:,=".indexOf(c)>=0){ res+='<span class="p">'+esc(c)+"</span>"; i++; continue; }
    #|      res+=esc(c); i++;
    #|    }
    #|    mirror.innerHTML=res+"\n";
    #|    rectsDirty=true;
    #|  }
    #|
    #|  // ---------- the response, one line per JSON line ----------
    #|  var root="Query", schema={}, byPath={};
    #|
    #|  function declared(path){
    #|    if(!path||path.indexOf("data.")!==0) return "";
    #|    var segs=path.slice(5).split("."), cur=root, str="";
    #|    for(var i=0;i<segs.length;i++){
    #|      var seg=segs[i].replace(/\[\d+\]/g,"");
    #|      var fields=schema[cur];
    #|      if(!fields||!fields[seg]) return str;
    #|      str=fields[seg];
    #|      cur=str.replace(/[[\]!]/g,"");
    #|    }
    #|    return str;
    #|  }
    #|
    #|  function leaf(v){
    #|    if(v===null) return '<span class="q">null</span>';
    #|    if(typeof v==="string") return '<span class="s">"'+esc(v)+'"</span>';
    #|    if(typeof v==="number") return '<span class="n">'+v+"</span>";
    #|    if(typeof v==="boolean") return '<span class="q">'+v+"</span>";
    #|    return esc(String(v));
    #|  }
    #|
    #|  function line(path,field,depth,html){
    #|    return '<div class="ln" data-path="'+esc(path)+'" data-f="'+esc(field)+'"'+
    #|      ' data-ann="'+esc(declared(path))+'" style="--d:'+depth+'">'+html+"</div>";
    #|  }
    #|
    #|  function render(value){
    #|    var rows=[];
    #|    (function walk(v,key,path,depth,tail,carry){
    #|      var name=key===null?carry:key;
    #|      var at=path?(key===null?path:path+"."+key):(key||"");
    #|      var lead=key===null?"":'<span class="k">"'+esc(key)+'"</span><span class="p">:</span> ';
    #|      if(v===null||typeof v!=="object"){
    #|        rows.push(line(at,name,depth,lead+leaf(v)+tail)); return;
    #|      }
    #|      if(Array.isArray(v)){
    #|        if(!v.length){ rows.push(line(at,name,depth,lead+'<span class="p">[]</span>'+tail)); return; }
    #|        rows.push(line(at,name,depth,lead+'<span class="p">[</span>'));
    #|        for(var i=0;i<v.length;i++)
    #|          walk(v[i],null,at+"["+i+"]",depth+1,i<v.length-1?'<span class="p">,</span>':"",name);
    #|        rows.push(line(at,name,depth,'<span class="p">]</span>'+tail));
    #|        return;
    #|      }
    #|      var keys=Object.keys(v);
    #|      if(!keys.length){ rows.push(line(at,name,depth,lead+'<span class="p">{}</span>'+tail)); return; }
    #|      rows.push(line(at,name,depth,lead+'<span class="p">{</span>'));
    #|      for(var j=0;j<keys.length;j++)
    #|        walk(v[keys[j]],keys[j],at,depth+1,j<keys.length-1?'<span class="p">,</span>':"",name);
    #|      rows.push(line(at,name,depth,'<span class="p">}</span>'+tail));
    #|    })(value,null,"",0,"","");
    #|    return rows.join("");
    #|  }
    #|
    #|  // ---------- lighting a field on both sides ----------
    #|  var rects=[], rectsDirty=true, lastFocus=null;
    #|
    #|  function clearFocus(){
    #|    lastFocus=null;
    #|    play.removeAttribute("data-focus");
    #|    crumb.textContent="";
    #|    Array.prototype.forEach.call(mirror.querySelectorAll(".f.hot"),function(el){
    #|      el.classList.remove("hot");
    #|    });
    #|    Array.prototype.forEach.call(out.querySelectorAll(".ln.hot,.ln.anc"),function(el){
    #|      el.classList.remove("hot","anc");
    #|    });
    #|  }
    #|
    #|  function ancestors(path){
    #|    var parts=path.split("."), res=[];
    #|    for(var i=1;i<parts.length;i++) res.push(parts.slice(0,i).join("."));
    #|    return res;
    #|  }
    #|
    #|  function focus(name,path){
    #|    if(!name){ clearFocus(); return; }
    #|    lastFocus={name:name,path:path||null};
    #|    play.setAttribute("data-focus",name);
    #|    Array.prototype.forEach.call(mirror.querySelectorAll(".f"),function(el){
    #|      el.classList.toggle("hot",el.getAttribute("data-f")===name);
    #|    });
    #|    var lines=out.querySelectorAll(".ln");
    #|    for(var i=0;i<lines.length;i++) lines[i].classList.remove("hot","anc");
    #|    var hits=[];
    #|    if(path&&byPath[path]) hits=byPath[path].slice();
    #|    else for(var k=0;k<lines.length;k++)
    #|      if(lines[k].getAttribute("data-f")===name) hits.push(lines[k]);
    #|    if(!hits.length){ play.removeAttribute("data-focus"); crumb.textContent=""; return; }
    #|    hits.forEach(function(l){
    #|      l.classList.add("hot");
    #|      ancestors(l.getAttribute("data-path")).forEach(function(p){
    #|        var a=byPath[p];
    #|        if(a) a.forEach(function(el){ if(hits.indexOf(el)<0) el.classList.add("anc"); });
    #|      });
    #|    });
    #|    crumb.textContent=(hits.length>1?hits.length+" lines · ":"")+
    #|      (path||hits[0].getAttribute("data-path")).replace(/^data\./,"");
    #|  }
    #|
    #|  function cacheRects(){
    #|    rects=[];
    #|    Array.prototype.forEach.call(mirror.querySelectorAll(".f"),function(el){
    #|      rects.push({el:el,r:el.getBoundingClientRect()});
    #|    });
    #|    rectsDirty=false;
    #|  }
    #|
    #|  function tokenAt(x,y){
    #|    for(var i=0;i<rects.length;i++){
    #|      var r=rects[i].r;
    #|      if(x>=r.left-1&&x<=r.right+1&&y>=r.top-1&&y<=r.bottom+1) return rects[i].el;
    #|    }
    #|    return null;
    #|  }
    #|
    #|  function show(parsed){
    #|    out.innerHTML=render(parsed);
    #|    byPath={};
    #|    Array.prototype.forEach.call(out.querySelectorAll(".ln"),function(l){
    #|      var p=l.getAttribute("data-path");
    #|      if(!p) return;
    #|      (byPath[p]||(byPath[p]=[])).push(l);
    #|    });
    #|    if(lastFocus) focus(lastFocus.name,lastFocus.path);
    #|  }
    #|
    #|  // the button lets off one breath on every press
    #|  function fire(){
    #|    var b=document.getElementById("run");
    #|    if(!b) return;
    #|    b.classList.remove("firing");
    #|    void b.offsetWidth;
    #|    b.classList.add("firing");
    #|    clearTimeout(b.fireT);
    #|    b.fireT=setTimeout(function(){ b.classList.remove("firing") },950);
    #|  }
    #|
    #|  // ---------- running an operation ----------
    #|  function run(){
    #|    fire();
    #|    var payload={query:q.value};
    #|    var raw=vars.value.trim();
    #|    if(raw&&raw!=="{}"){
    #|      try{ payload.variables=JSON.parse(raw) }
    #|      catch(e){
    #|        state.textContent="variables are not JSON"; state.className="state bad";
    #|        out.textContent="the variables box is not valid JSON:\n\n"+String(e);
    #|        return;
    #|      }
    #|    }
    #|    state.textContent="running…"; state.className="state";
    #|    var t0=performance.now();
    #|    fetch(ENDPOINT,{
    #|      method:"POST",
    #|      headers:{"content-type":"application/json","accept":"application/json"},
    #|      body:JSON.stringify(payload)
    #|    }).then(function(r){
    #|      return r.text().then(function(text){ return {status:r.status,text:text} });
    #|    }).then(function(res){
    #|      var ms=Math.round(performance.now()-t0);
    #|      var parsed;
    #|      try{ parsed=JSON.parse(res.text) }
    #|      catch(e){
    #|        state.textContent=res.status+" · not JSON"; state.className="state bad";
    #|        out.textContent=res.text;
    #|        return;
    #|      }
    #|      var bad=parsed.errors&&parsed.errors.length>0;
    #|      state.textContent=res.status+" · "+ms+" ms";
    #|      state.className="state "+(bad?"bad":"ok");
    #|      show(parsed);
    #|    }).catch(function(e){
    #|      state.textContent="the request did not go through"; state.className="state bad";
    #|      out.textContent=String(e);
    #|    });
    #|  }
    #|
    #|  // ---------- the schema drawer ----------
    #|  var INTRO="{ __schema { types { name kind fields { name type { kind name ofType { kind name ofType { kind name ofType { kind name } } } } } } } }";
    #|
    #|  function typeName(t){
    #|    if(!t) return "?";
    #|    if(t.kind==="NON_NULL") return typeName(t.ofType)+"!";
    #|    if(t.kind==="LIST") return "["+typeName(t.ofType)+"]";
    #|    return t.name||"?";
    #|  }
    #|
    #|  function insert(name){
    #|    var s=q.selectionStart, e=q.selectionEnd, v=q.value;
    #|    q.value=v.slice(0,s)+name+v.slice(e);
    #|    q.focus();
    #|    q.selectionStart=q.selectionEnd=s+name.length;
    #|    paint(q.value);
    #|  }
    #|
    #|  function readSchema(){
    #|    fetch(ENDPOINT,{
    #|      method:"POST",
    #|      headers:{"content-type":"application/json","accept":"application/json"},
    #|      body:JSON.stringify({query:INTRO})
    #|    }).then(function(r){ return r.json() })
    #|      .then(function(res){
    #|        if(!res.data||!res.data.__schema){
    #|          types.innerHTML='<p class="empty">the endpoint answered no schema</p>';
    #|          return;
    #|        }
    #|        var list=res.data.__schema.types.filter(function(t){
    #|          return t.name.indexOf("__")!==0;
    #|        });
    #|        list.forEach(function(t){
    #|          if(!t.fields) return;
    #|          var f={};
    #|          t.fields.forEach(function(x){ f[x.name]=typeName(x.type) });
    #|          schema[t.name]=f;
    #|        });
    #|        types.innerHTML=list.map(function(t){
    #|          var rows=(t.fields||[]).map(function(f){
    #|            return '<button data-name="'+esc(f.name)+'"><b>'+esc(f.name)+
    #|              "</b><i>"+esc(typeName(f.type))+"</i></button>";
    #|          }).join("");
    #|          // a scalar has no fields, so it gets a heading and nothing else
    #|          return "<h3>"+esc(t.name)+"<span>"+t.kind.toLowerCase()+"</span></h3>"+rows;
    #|        }).join("");
    #|      }).catch(function(){
    #|        types.innerHTML='<p class="empty">the schema could not be read</p>';
    #|      });
    #|  }
    #|
    #|  // ---------- wiring ----------
    #|  document.getElementById("run").addEventListener("click",run);
    #|  var open=false;
    #|  function toggleDoc(next){
    #|    open=next;
    #|    if(open) doc.setAttribute("data-open","");
    #|    else doc.removeAttribute("data-open");
    #|    doc.setAttribute("aria-hidden",open?"false":"true");
    #|    document.getElementById("docs").setAttribute("aria-expanded",open?"true":"false");
    #|    if(open&&!types.querySelector("h3")) readSchema();
    #|  }
    #|  document.getElementById("docs").addEventListener("click",function(){ toggleDoc(!open) });
    #|  document.getElementById("doc-close").addEventListener("click",function(){ toggleDoc(false) });
    #|  document.getElementById("filter").addEventListener("input",function(ev){
    #|    var s=ev.target.value.toLowerCase();
    #|    Array.prototype.forEach.call(types.querySelectorAll("h3,button"),function(el){
    #|      var hit=!s||el.textContent.toLowerCase().indexOf(s)>=0;
    #|      el.style.display=hit?"":"none";
    #|    });
    #|  });
    #|  types.addEventListener("click",function(ev){
    #|    var b=ev.target.closest("button[data-name]");
    #|    if(b) insert(b.getAttribute("data-name"));
    #|  });
    #|  q.addEventListener("keydown",function(ev){
    #|    if((ev.metaKey||ev.ctrlKey)&&ev.key==="Enter"){ ev.preventDefault(); run(); }
    #|  });
    #|  q.addEventListener("input",function(){ paint(q.value) });
    #|  addEventListener("resize",function(){ rectsDirty=true },{passive:true});
    #|  q.addEventListener("scroll",function(){
    #|    mirror.style.transform="translateY("+(-q.scrollTop)+"px)";
    #|    rectsDirty=true;
    #|  },{passive:true});
    #|  q.addEventListener("mousemove",function(ev){
    #|    if(rectsDirty) cacheRects();
    #|    var el=tokenAt(ev.clientX,ev.clientY);
    #|    if(el) focus(el.getAttribute("data-f"),null); else clearFocus();
    #|  });
    #|  q.addEventListener("mouseleave",clearFocus);
    #|  out.addEventListener("mouseover",function(ev){
    #|    var l=ev.target.closest(".ln");
    #|    if(l) focus(l.getAttribute("data-f"),l.getAttribute("data-path"));
    #|  });
    #|  out.addEventListener("mouseleave",clearFocus);
    #|  paint(q.value);
    #|  readSchema();
    #|  run();
    #|})();
    #|  </script>
    #|</body>
    #|</html>
  tail
}

///|
/// The MoonQL page, wired to `endpoint`. The endpoint may be relative: the page
/// is served by the endpoint it talks to, so a relative path is the normal case.
fn site_page(endpoint : String) -> String {
  site_head() + endpoint + site_tail()
}
