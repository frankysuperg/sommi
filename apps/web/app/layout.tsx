import './estilos.css'
import { headers } from 'next/headers'

export const dynamic = 'force-dynamic'
export const metadata = { title: 'Sommi · Acceso al panel', robots: { index: false } }

function Agenda() {
  return <svg className="agenda" viewBox="0 0 440 300" aria-hidden="true">
    <defs>
      <linearGradient id="hoja" x2=".3" y2="1">
        <stop stopColor="#fff"/><stop offset="1" stopColor="#eef1ff"/>
      </linearGradient>
      <linearGradient id="azul" x2=".6" y2="1">
        <stop stopColor="#729dff"/><stop offset="1" stopColor="#2456ec"/>
      </linearGradient>
      <filter id="sombra" x="-50%" y="-50%" width="210%" height="220%">
        <feDropShadow dx="0" dy="14" stdDeviation="13" floodColor="#3850ac" floodOpacity=".23"/>
      </filter>
    </defs>
    <ellipse cx="220" cy="155" rx="207" ry="78" transform="rotate(-18 220 155)" fill="none" stroke="white" strokeWidth="2" strokeDasharray="6 8"/>
    <g transform="rotate(-9 212 147)" filter="url(#sombra)">
      <rect x="94" y="52" width="252" height="205" rx="29" fill="#9aaff9"/>
      <rect x="94" y="44" width="252" height="205" rx="29" fill="url(#hoja)"/>
      <path d="M94 107V73Q94 44 123 44H317Q346 44 346 73V107Z" fill="url(#azul)"/>
      {[144,220,296].map(x => <g key={x}>
        <circle cx={x} cy="71" r="11" fill="#2549c6"/>
        <rect x={x-7} y="26" rx="7" width="14" height="50" fill="white"/>
      </g>)}
      {Array.from({length:15}, (_,i) => <rect key={i} x={119+i%5*42} y={126+Math.floor(i/5)*36}
        width="32" height="24" rx="7" fill={i===7?'#3464f5':i===3||i===10?'#a3baff':'#dce4fb'}/>)}
      <path d="m212 173 6 6 10-12" stroke="white" strokeWidth="3" strokeLinecap="round" fill="none"/>
    </g>
    <g filter="url(#sombra)">
      <circle cx="336" cy="211" r="56" fill="#fff"/>
      <circle cx="336" cy="211" r="46" fill="#ffe0b0"/>
      <path d="M336 181V211L357 222" stroke="#242f61" strokeWidth="8" strokeLinecap="round" fill="none"/>
    </g>
    <path d="M62 63Q65 83 84 86Q65 89 62 109Q59 89 40 86Q59 83 62 63M380 35Q382 50 395 52Q382 54 380 69Q378 54 365 52Q378 50 380 35" fill="#4167ec"/>
    <circle cx="65" cy="217" r="10" fill="#ffbc78"/>
  </svg>
}

export default async function Layout({ children }: { children: React.ReactNode }) {
  if ((await headers()).get('x-sitio')==='1') return <html lang="es-MX"><body className="publico">{children}</body></html>
  return <html lang="es-MX"><body><main>
    <aside>
      <div className="marca"><svg aria-hidden="true" viewBox="0 0 40 40" width="38" height="38">
        {[0,45,90,135].map(a => <rect key={a} x="15" width="10" height="40" rx="5" transform={`rotate(${a} 20 20)`} fill="#2856ef"/>)}
        <circle cx="20" cy="20" r="5" fill="white"/>
      </svg>sommi</div>
      <Agenda/>
      <div className="lema"><h2>Tu día, en orden.</h2><p>Organiza tus citas, tu equipo y tus cobros desde un solo lugar.</p></div>
    </aside>
    <section>{children}</section>
  </main></body></html>
}
