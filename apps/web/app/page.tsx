import { redirect } from 'next/navigation'
import { sesion } from '../lib/sesion'
import Formulario from './formulario'

export default async function Inicio({ searchParams }: { searchParams: Promise<{ actualizada?: string }> }) {
  if (await sesion()) redirect('/panel')
  return <Formulario accion="entrar" actualizada={(await searchParams).actualizada === '1'}/>
}
