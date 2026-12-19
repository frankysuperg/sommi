import '../b/sitio.css'
import Checkout from './checkout'

export const metadata={title:'Pago de tu cita',robots:{index:false,follow:false}}
export default function Pago() {
  return <main className="sitio"><article className="ficha"><Checkout/></article></main>
}
