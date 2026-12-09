(()=>{'use strict';
const from=new URLSearchParams(location.search).get('from');
const destinations={
 'owner-admin':{href:'./admin.html',label:'العودة إلى لوحة الإدارة'},
 'supervisor':{href:'./supervisor.html',label:'العودة إلى تطبيق المشرف'}
};
const target=destinations[from];if(!target||document.getElementById('maarefReturnLink'))return;
const link=document.createElement('a');link.id='maarefReturnLink';link.href=target.href;link.textContent='← '+target.label;
link.setAttribute('aria-label',target.label);
Object.assign(link.style,{display:'inline-flex',alignItems:'center',justifyContent:'center',gap:'6px',padding:'8px 12px',margin:'6px',borderRadius:'10px',background:'#e8f2ec',color:'#176b4a',fontWeight:'800',fontSize:'13px',textDecoration:'none',border:'1px solid #cfe0d5',whiteSpace:'nowrap'});
const host=document.querySelector('.top-actions')||document.querySelector('header.top')||document.querySelector('header')||document.body;
host.prepend(link);
})();