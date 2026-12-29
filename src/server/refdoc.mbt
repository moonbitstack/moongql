///|
/// One type's section: the heading with its kind, the description, the
/// interfaces it implements, and the body each kind of type has.
fn type_section(
  schema : @schema.Schema,
  name : String,
  kind : String,
  description : String?,
  implements : Array[String],
  body : String,
  anchor? : String,
) -> String {
  let out = StringBuilder()
  let id = match anchor {
    Some(a) => a
    None => name
  }
  out.write_string("<section class=\"type\" id=\"" + html_escape(id) + "\">")
  out.write_string("<h2><span class=\"name\">" + html_escape(name) + "</span>")
  out.write_string("<span class=\"kind\">" + html_escape(kind) + "</span></h2>")
  match description {
    Some(d) => out.write_string("<p class=\"lede\">" + html_escape(d) + "</p>")
    None => ()
  }
  if !implements.is_empty() {
    out.write_string("<p class=\"impl\">Implements ")
    let mut first = true
    for i in implements {
      if !first {
        out.write_string("<span class=\"p\">, </span>")
      }
      first = false
      out.write_string(type_link(schema, i))
    }
    out.write_string("</p>")
  }
  out.write_string(body)
  out.write_string("</section>")
  out.to_string()
}

///|
/// The stylesheet. One set of variables, a serif for prose, a mono for
/// signatures, and every scrollable region — the page, the rail, a field row that
/// runs long — carrying the site's own bar rather than the browser's.
fn reference_style() -> String {
  let css =
    #|<style>
    #|  :root{
    #|    --bg:#07060a; --panel:#100d17; --panel-2:#151120;
    #|    --ink:#e9e3d4; --muted:#9b917c; --faint:#6d6555;
    #|    --gold:#c9a84c; --gold-hi:#eed89b; --hair:rgba(201,168,76,.22);
    #|    --serif:"Cormorant Garamond",ui-serif,Georgia,serif;
    #|    --caps:"Cinzel",ui-serif,Georgia,serif;
    #|    --mono:"JetBrains Mono",ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;
    #|    --sans:Inter,system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;
    #|  }
    #|  *{box-sizing:border-box}
    #|  html,body{margin:0;background:var(--bg);color:var(--ink)}
    #|  body{font-family:var(--sans);font-size:15px;line-height:1.6;-webkit-font-smoothing:antialiased}
    #|  a{color:var(--gold-hi);text-decoration:none}
    #|  a:hover{color:#fff;text-decoration:underline;text-underline-offset:3px}
    #|  header.top{position:sticky;top:0;z-index:5;display:flex;align-items:center;gap:18px;
    #|    padding:14px 26px;background:color-mix(in srgb,var(--bg) 88%,transparent);
    #|    border-bottom:1px solid var(--hair);backdrop-filter:blur(8px)}
    #|  header.top .mark{font-family:var(--caps);letter-spacing:.18em;text-transform:uppercase;
    #|    font-size:12px;color:var(--gold)}
    #|  header.top .mark b{display:block;font-weight:500;font-size:16px;letter-spacing:.06em;
    #|    text-transform:none;color:var(--ink);font-family:var(--serif)}
    #|  header.top .endpoint{font-family:var(--mono);font-size:12px;color:var(--muted);
    #|    overflow-wrap:anywhere}
    #|  header.top form{margin-left:auto}
    #|  header.top input{width:250px;max-width:42vw;padding:7px 11px;border-radius:2px;
    #|    border:1px solid var(--hair);background:var(--panel);color:var(--ink);
    #|    font-family:var(--mono);font-size:12px;outline:none}
    #|  header.top input:focus{border-color:var(--gold);box-shadow:0 0 0 2px rgba(201,168,76,.15)}
    #|  .shell{display:grid;grid-template-columns:minmax(0,236px) minmax(0,1fr);gap:0}
    #|  nav.rail{position:sticky;top:57px;align-self:start;height:calc(100dvh - 57px);
    #|    overflow-y:auto;padding:22px 14px 60px 26px;border-right:1px solid var(--hair)}
    #|  nav.rail .group{margin:0 0 20px}
    #|  nav.rail .group h3{margin:0 0 6px;font-family:var(--caps);font-size:11px;
    #|    letter-spacing:.16em;text-transform:uppercase;color:var(--faint);font-weight:400}
    #|  nav.rail a{display:block;padding:2px 0;font-family:var(--mono);font-size:12.5px;
    #|    color:var(--muted);border-left:1px solid transparent;padding-left:9px}
    #|  nav.rail a:hover{color:var(--ink);border-left-color:var(--gold);text-decoration:none}
    #|  main.doc{padding:40px 46px 120px;max-width:1080px}
    #|  .lede-block h1{font-family:var(--serif);font-weight:400;font-size:40px;margin:0 0 6px;
    #|    letter-spacing:.01em}
    #|  .lede-block p{color:var(--muted);max-width:62ch;margin:0 0 10px}
    #|  .counts{display:flex;flex-wrap:wrap;gap:22px;margin:22px 0 40px;
    #|    padding:16px 0;border-top:1px solid var(--hair);border-bottom:1px solid var(--hair)}
    #|  .counts div{font-family:var(--caps);font-size:11px;letter-spacing:.14em;
    #|    text-transform:uppercase;color:var(--faint)}
    #|  .counts b{display:block;font-family:var(--serif);font-size:26px;letter-spacing:0;
    #|    text-transform:none;color:var(--gold-hi);font-weight:400}
    #|  section.type{padding-top:26px;margin-bottom:34px;border-top:1px solid var(--hair)}
    #|  section.type h2{display:flex;align-items:baseline;gap:12px;margin:0 0 4px;font-weight:400}
    #|  section.type h2 .name{font-family:var(--serif);font-size:28px;color:var(--ink)}
    #|  section.type h2 .kind{font-family:var(--caps);font-size:10.5px;letter-spacing:.16em;
    #|    text-transform:uppercase;color:var(--gold);border:1px solid var(--hair);
    #|    padding:2px 8px}
    #|  section.type .lede{color:var(--muted);max-width:66ch;margin:0 0 14px}
    #|  section.type .impl{color:var(--muted);font-size:13px;margin:0 0 12px}
    #|  .fields{border-top:1px solid rgba(201,168,76,.1)}
    #|  .field{padding:11px 0;border-bottom:1px solid rgba(201,168,76,.1)}
    #|  .sig{font-family:var(--mono);font-size:13px;overflow-x:auto;white-space:nowrap;
    #|    padding-bottom:2px}
    #|  .sig .fname{color:var(--ink)}
    #|  .sig .aname{color:var(--gold-hi)}
    #|  .sig .t{color:#8fb7d9}
    #|  .sig .p{color:var(--faint)}
    #|  .sig .def{color:var(--muted)}
    #|  .field .desc{color:var(--muted);font-size:13.5px;margin-top:3px;max-width:70ch;
    #|    overflow-wrap:anywhere}
    #|  .field .dep{color:#e8837a;font-size:13px;margin-top:3px}
    #|  .values{display:flex;flex-wrap:wrap;gap:8px;margin:0 0 6px}
    #|  .values code{font-family:var(--mono);font-size:12.5px;color:var(--gold-hi);
    #|    border:1px solid var(--hair);padding:3px 8px}
    #|  .empty{color:var(--faint);font-size:13px;margin:6px 0 0}
    #|  footer.foot{margin-top:60px;padding-top:18px;border-top:1px solid var(--hair);
    #|    color:var(--faint);font-size:12px;font-family:var(--mono)}
    #|  .hidden{display:none}
    #|  @media (width <= 860px){
    #|    .shell{grid-template-columns:minmax(0,1fr)}
    #|    nav.rail{position:static;height:auto;max-height:38dvh;border-right:0;
    #|      border-bottom:1px solid var(--hair);padding:16px 18px}
    #|    main.doc{padding:24px 18px 80px}
    #|    header.top{flex-wrap:wrap;gap:10px;padding:12px 18px}
    #|    header.top form{margin-left:0;width:100%}
    #|    header.top input{width:100%;max-width:none}
    #|    .lede-block h1{font-size:30px}
    #|  }
    #|  @media (prefers-reduced-motion:reduce){*{animation:none!important;transition:none!important}}
    #|  @supports selector(::-webkit-scrollbar){
    #|    html::-webkit-scrollbar{width:10px;height:10px}
    #|    html::-webkit-scrollbar-track{background:transparent}
    #|    html::-webkit-scrollbar-thumb{border-radius:99px;border:3px solid transparent;
    #|      background-clip:content-box;background-color:color-mix(in srgb,var(--gold) 34%,transparent)}
    #|    html.at-top::-webkit-scrollbar-thumb{background:transparent}
    #|    nav.rail::-webkit-scrollbar,.sig::-webkit-scrollbar{width:8px;height:8px}
    #|    nav.rail::-webkit-scrollbar-track,.sig::-webkit-scrollbar-track{background:transparent}
    #|    nav.rail::-webkit-scrollbar-thumb,.sig::-webkit-scrollbar-thumb{border-radius:99px;
    #|      border:2px solid transparent;background-clip:content-box;
    #|      background-color:color-mix(in srgb,var(--gold) 14%,transparent)}
    #|    nav.rail:hover::-webkit-scrollbar-thumb,.sig:hover::-webkit-scrollbar-thumb{
    #|      background-color:color-mix(in srgb,var(--gold) 40%,transparent)}
    #|  }
    #|  @supports not selector(::-webkit-scrollbar){
    #|    html{scrollbar-width:thin;scrollbar-color:color-mix(in srgb,var(--gold) 36%,transparent) transparent}
    #|    html.at-top{scrollbar-color:transparent transparent}
    #|    nav.rail{scrollbar-width:thin;scrollbar-color:color-mix(in srgb,var(--gold) 18%,transparent) transparent}
    #|  }
    #|  html,button,input{font-variant-ligatures:no-contextual}
    #|</style>
  css
}

///|
/// The script: the search that narrows the rail and the page together, and the
/// scrollbar that is only visible once the page has moved.
fn reference_script() -> String {
  let script =
    #|<script>
    #|  (() => {
    #|    const root = document.documentElement;
    #|    const mark = () => root.classList.toggle('at-top', scrollY === 0);
    #|    addEventListener('scroll', mark, { passive: true });
    #|    mark();
    #|    const box = document.getElementById('q');
    #|    const links = [...document.querySelectorAll('nav.rail a')];
    #|    const sections = [...document.querySelectorAll('section.type')];
    #|    const groups = [...document.querySelectorAll('nav.rail .group')];
    #|    box?.addEventListener('input', () => {
    #|      const q = box.value.trim().toLowerCase();
    #|      for (const s of sections) {
    #|        s.classList.toggle('hidden', q !== '' && !s.id.toLowerCase().includes(q));
    #|      }
    #|      for (const a of links) {
    #|        a.classList.toggle('hidden', q !== '' && !a.dataset.name.includes(q));
    #|      }
    #|      for (const g of groups) {
    #|        g.classList.toggle('hidden', !g.querySelector('a:not(.hidden)'));
    #|      }
    #|    });
    #|    box?.addEventListener('keydown', (e) => { if (e.key === 'Escape') { box.value = ''; box.dispatchEvent(new Event('input')); } });
    #|  })();
    #|</script>
  script
}
