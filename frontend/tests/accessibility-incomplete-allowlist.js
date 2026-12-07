// Inconclusivos do axe só podem ser aceitos temporariamente quando cada entrada
// possui uma justificativa revisável e uma validade. Entradas expiradas, ausentes
// ou que deixaram de ocorrer reprovam o gate.
export const accessibilityIncompleteAllowlist = [
  {
    surface: 'cadastro',
    rule: 'color-contrast',
    justification: 'O painel de marca usa fundo em gradiente, que o axe não avalia. Revisão manual em 2026-12-07 '
      + 'amostrando os pixels do gradiente atrás de cada texto (pior caso de toda a área): '
      + '"agora." 5.45:1 (texto grande, mínimo 3:1); .auth__foot 6.41:1; .auth__quote 8.15:1; '
      + 'checklist 9.02:1; h2 12.74:1; .auth__word 16.20:1. Todos atendem WCAG AA.',
    reviewedAt: '2026-12-07',
    expiresAt: '2027-03-31',
  },
];
