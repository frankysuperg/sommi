import { ImageResponse } from 'next/og'
import { contraste, sitio, type Ruta } from '../../../../lib/sitio'

export async function GET(_:Request,{params}:Ruta) {
  const n = await sitio((await params).slug)
  const fondo = n.primary_color || '#294ddb'
  return new ImageResponse(<div style={{display:'flex',width:'100%',height:'100%',padding:85,flexDirection:'column',
    justifyContent:'center',background:fondo,color:contraste(fondo),fontSize:80}}>
    {n.name}<div style={{display:'flex',fontSize:38,marginTop:30}}>{[n.city,'Reserva tu cita'].filter(Boolean).join(' · ')}</div>
  </div>,{width:1200,height:630})
}
