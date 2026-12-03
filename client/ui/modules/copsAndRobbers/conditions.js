export function holds(cond, valueOf) {
  if (!cond) return true
  if (cond.any) return Array.isArray(cond.any) && cond.any.some(alternative => holds(alternative, valueOf))

  const value = valueOf(cond.key)
  if (value == null) return false
  if (cond.is != null) return value === cond.is
  if (cond.oneOf) return Array.isArray(cond.oneOf) && cond.oneOf.some(option => value === option)
  return typeof value === "number" && value > cond.above
}
