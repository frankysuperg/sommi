export class ErrorPanel extends Error {
  status: number
  constructor(mensaje: string, status = 422) { super(mensaje); this.status = status }
}

export function centavos(valor: string, porcentaje = false) {
  if (!(porcentaje ? /^\d{1,3}(\.\d)?$/ : /^\d{1,10}(\.\d{1,2})?$/).test(valor))
    throw new ErrorPanel(porcentaje ? 'Usa hasta un decimal en las comisiones.' : 'Indica un monto positivo o cero, con hasta dos decimales.')
  const [entero, fraccion = ''] = valor.split('.')
  const resultado = Number(entero) * 100 + Number(fraccion.padEnd(2,'0'))
  if (porcentaje && resultado > 10000) throw new ErrorPanel('La comisión no puede superar el 100 %.')
  return resultado
}

export const comision = (neto:number,puntos:number) => Number((BigInt(neto)*BigInt(puntos)+5000n)/10000n)
export const metodos = ['efectivo','tarjeta','transferencia','otro']
