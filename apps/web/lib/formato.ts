export const pesos = (centavos:number) => new Intl.NumberFormat('es-MX',{
  style:'currency',currency:'MXN',minimumFractionDigits:2
}).format(centavos/100)

export function fechaHora(inicio:string,zona:string,soloHora=false) {
  return new Intl.DateTimeFormat('es-MX',{timeZone:zona,dateStyle:soloHora?undefined:'full',
    timeStyle:'short',hour12:true}).format(new Date(inicio))
}

export function politica(horas:number) {
  const plazo = horas ? `con al menos ${horas} h de anticipación` : 'hasta la hora de inicio'
  return `Puedes cancelar o reprogramar ${plazo}. Si pagaste por adelantado, el reembolso es total dentro del plazo o si el negocio cancela. Fuera de plazo o si no asistes, no hay reembolso.`
}
