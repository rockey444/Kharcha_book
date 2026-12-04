const C="kb-9840b5145e";const ASSETS=["./","index.html","manifest.webmanifest","xlsx.full.min.js","anthropic-sdk.mjs","icon-192.png","icon-512.png","icon-maskable-512.png","favicon.png","apple-touch-icon.png","sc-quick.png","sc-add.png","sc-income.png","sc-udhaar.png"];
const B=C.slice(3),isNew=t=>t.indexOf('name="kb-build" content="'+B+'"')>0,htm=t=>new Response(t,{headers:{"content-type":"text/html; charset=utf-8"}});
/* the page is fetched by a URL no cache has seen, and kept only if it is this very build, so a stale copy can never get stuck */
self.addEventListener("install",e=>{e.waitUntil(caches.open(C).then(c=>Promise.all([c.addAll(ASSETS.filter(u=>u!=="index.html").map(u=>new Request(u,{cache:"reload"}))),
 fetch("index.html?b="+B,{cache:"reload"}).then(r=>r.ok?r.text():Promise.reject(new Error("page"))).then(t=>{if(!isNew(t))throw new Error("stale page");return c.put("index.html",htm(t))})])).then(()=>self.skipWaiting()))});
self.addEventListener("activate",e=>{e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(x=>x!==C&&x!=="kb-share"&&!x.startsWith("kb-ocr")&&!x.endsWith("-fonts")).map(x=>caches.delete(x)))).then(()=>self.clients.claim()))});
self.addEventListener("message",e=>{if(e.data&&e.data.kbSkip)self.skipWaiting()});
self.addEventListener("push",e=>{let d={};try{d=e.data?e.data.json():{}}catch(x){d={body:e.data?e.data.text():""}}
 const tell=d.kbPlan?self.clients.matchAll({type:"window",includeUncontrolled:true}).then(l=>l.forEach(c=>{try{c.postMessage({kbPlan:1})}catch(x){}})):Promise.resolve();
 e.waitUntil(Promise.all([tell,self.registration.showNotification(d.title||"Kharcha Book",{body:d.body||"",icon:"icon-192.png",badge:"icon-192.png",tag:d.tag||"kb-push",renotify:true,data:{url:d.url||"./"}})]))});
self.addEventListener("notificationclick",e=>{e.notification.close();const u=new URL((e.notification.data&&e.notification.data.url)||"./",self.registration.scope).href;
 e.waitUntil(self.clients.matchAll({type:"window",includeUncontrolled:true}).then(l=>{for(const c of l){if("focus" in c){try{c.postMessage({kbNav:new URL(u).hash.slice(1)})}catch(x){}return c.focus()}}return self.clients.openWindow(u)}))});
self.addEventListener("fetch",e=>{const r=e.request;
 if(r.method==="POST"&&new URL(r.url).pathname===new URL("./",self.registration.scope).pathname){e.respondWith((async()=>{const f=await r.formData();const img=f.getAll("image").find(x=>x&&x.size);
   if(img){const c=await caches.open("kb-share");await c.put("shared-image",new Response(img,{headers:{"content-type":img.type||"image/jpeg"}}));return Response.redirect(new URL("./?shared=image",self.registration.scope).href,303)}
   const p=new URLSearchParams();["title","text","url"].forEach(k=>{const v=f.get(k);if(v)p.set(k,v)});return Response.redirect(new URL("./?"+p.toString(),self.registration.scope).href,303)})());return}
 if(r.method!=="GET")return;const u=new URL(r.url);
 if(r.mode==="navigate"){/* open instantly from the cache; fetch the page in the background for next time (a slow mobile network no longer delays opening) */
  e.respondWith(caches.open(C).then(c=>c.match("index.html").then(m=>{const net=fetch(r.url,{cache:"no-cache",credentials:"same-origin"}).then(res=>{if(res&&res.ok&&res.type==="basic")res.clone().text().then(t=>{if(isNew(t))return c.put("index.html",htm(t))}).catch(()=>{});return res});if(m){e.waitUntil(net.catch(()=>{}));return m}return net.catch(()=>caches.match("index.html"))})));return}
 if(u.origin===location.origin&&u.pathname.includes("/ocr/")){e.respondWith(caches.open("kb-ocr-1").then(c=>c.match(r).then(m=>m||fetch(r).then(res=>{if(res.ok)c.put(r,res.clone());return res}))));return}
 if(u.origin===location.origin&&u.searchParams.has("kbfresh"))return;
 if(u.origin===location.origin){e.respondWith(caches.match(r,{ignoreSearch:true}).then(m=>m||fetch(r)));return}
 if(u.hostname.endsWith("fonts.googleapis.com")||u.hostname.endsWith("fonts.gstatic.com")){e.respondWith(caches.open(C+"-fonts").then(c=>c.match(r).then(m=>m||fetch(r).then(res=>{c.put(r,res.clone());return res}))))}
});