// O build é servido sob o `base` do Vite ('/JustDoIt/', o subcaminho do GitHub
// Pages). As rotas do manifesto são relativas ao router, então os testes
// prefixam o base antes de navegar ou comparar pathname.
export const BASE_PATH = '/JustDoIt';

export function appUrl(path) {
  return `${BASE_PATH}${path}`;
}
