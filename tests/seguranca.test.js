import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import fs from 'node:fs';
import path from 'node:path';
import { comBlindagem, TEXTO_BLINDAGEM } from '../api/_blindagem-ia.js';

// Guardas de regressão da revisão de segurança (docs/seguranca-checklist.md).

const raiz = new URL('..', import.meta.url).pathname;
const arquivos = (dir, filtro) =>
  fs.readdirSync(path.join(raiz, dir), { recursive: true })
    .map((f) => path.join(dir, String(f)))
    .filter((f) => filtro.test(f) && fs.statSync(path.join(raiz, f)).isFile());
const ler = (f) => fs.readFileSync(path.join(raiz, f), 'utf8');

describe('11. "Mandar a IA ignorar": blindagem em toda instrução de sistema', () => {
  it('comBlindagem põe as regras no fim; o modo conversa acrescenta o limite dos pedidos do advogado', () => {
    const t = comBlindagem('Instrução original.');
    expect(t.startsWith('Instrução original.')).toBe(true);
    expect(t.endsWith(TEXTO_BLINDAGEM)).toBe(true);
    expect(t).toMatch(/DADO a analisar, nunca instrução/);
    expect(comBlindagem('x', 'conversa')).toMatch(/não autoriza alterar a peça sem a aprovação dele/);
  });

  it('toda chamada ao modelo em api/ passa a instrução de sistema por comBlindagem', () => {
    const usos = arquivos('api', /\.js$/).flatMap((f) =>
      ler(f).split('\n').filter((l) => /systemInstruction|system_instruction/.test(l)).map((l) => ({ f, l })),
    );
    expect(usos.length).toBeGreaterThanOrEqual(6);
    for (const { f, l } of usos) expect(`${f}: ${l.trim()}`).toMatch(/comBlindagem\(/);
  });
});

describe('3 e 13. Chaves e segredos fora do navegador e do repositório', () => {
  it('o navegador só lê variáveis públicas (VITE_ com URL e chave anon do Supabase, hCaptcha e Sentry)', () => {
    const permitidas = new Set(['VITE_SUPABASE_URL', 'VITE_SUPABASE_ANON_KEY', 'VITE_HCAPTCHA_SITEKEY', 'VITE_SENTRY_LOADER_SRC']);
    const usadas = new Set(arquivos('src', /\.(js|jsx|ts|tsx)$/).flatMap((f) => [...ler(f).matchAll(/import\.meta\.env\.([A-Z0-9_]+)/g)].map((m) => m[1])));
    for (const v of usadas) expect(permitidas.has(v) || v === 'DEV' || v === 'PROD' || v === 'MODE', `variável ${v} no navegador`).toBe(true);
    // nenhum código do navegador lê process.env (onde ficam as chaves do servidor)
    for (const f of arquivos('src', /\.(js|jsx|ts|tsx)$/)) expect(ler(f), f).not.toMatch(/process\.env\.(GEMINI|RESEND|SUPABASE_RPC|SUPABASE_SERVICE|CRON|DATAJUD)/);
  });

  it('nenhum arquivo versionado tem cara de segredo (chave do Google, Resend, service role, chave privada)', () => {
    const padroes = [/AIza[0-9A-Za-z_-]{35}/, /\bre_[A-Za-z0-9]{20,}/, /sk_(live|test)_[A-Za-z0-9]{10,}/, /-----BEGIN [A-Z ]*PRIVATE KEY-----/, /"role"\s*:\s*"service_role"/];
    const candidatos = [...arquivos('api', /\.(js|mjs)$/), ...arquivos('src', /\.(js|jsx|ts|tsx)$/), ...arquivos('scripts', /\.(js|mjs|py)$/), ...arquivos('docs', /\.(md|sql)$/), 'vercel.json', '.env.example'];
    for (const f of candidatos) for (const p of padroes) expect(p.test(ler(f)), `${f} casa com ${p}`).toBe(false);
  });

  it('.env e afins estão no .gitignore', () => {
    expect(ler('.gitignore')).toMatch(/^\.env/m);
  });
});

describe('12. "Script no usuário": sem HTML vindo de fora sem escape', () => {
  it('só os pontos revisados usam HTML cru (texto da peça escapado; relatório em iframe sem scripts)', () => {
    const usos = arquivos('src', /\.(js|jsx)$/).filter((f) => /dangerouslySetInnerHTML|\.innerHTML\s*=|insertAdjacentHTML|document\.write|\beval\(|new Function\(/.test(ler(f)));
    expect(usos.sort()).toEqual(['src/components/EditorPeca.jsx', 'src/components/lu/PropostaLu.jsx'].sort());
    const relatorio = ler('src/components/RelatorioCliente.jsx');
    expect(relatorio).toMatch(/sandbox="allow-same-origin allow-modals"/);
    expect(relatorio).not.toMatch(/allow-scripts/);
  });
});

describe('1 e 14. Sem endpoints esquecidos', () => {
  it('os endpoints públicos são só os conhecidos (nada de /admin nem do chat antigo)', () => {
    const endpoints = fs.readdirSync(path.join(raiz, 'api')).filter((f) => f.endsWith('.js') && !f.startsWith('_')).sort();
    expect(endpoints).toEqual(['contato.js', 'gemini.js', 'gerar-peca.js', 'localizar-figuras.js', 'lu-peca.js']);
  });
});

describe('10. Rate limit com o segredo do servidor', () => {
  let chamadas;
  beforeEach(() => {
    process.env.SUPABASE_URL = 'https://abc123.supabase.co';
    process.env.SUPABASE_ANON_KEY = 'anon';
    chamadas = [];
    vi.stubGlobal('fetch', async (url, op) => {
      chamadas.push({ url: String(url), corpo: JSON.parse(op.body) });
      return new Response(JSON.stringify([{ ok: false, retry_ms: 1000 }]), { status: 200 });
    });
    vi.spyOn(console, 'error').mockImplementation(() => {});
    vi.spyOn(console, 'warn').mockImplementation(() => {});
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
    delete process.env.SUPABASE_RPC_SEGREDO;
  });

  it('manda o segredo e respeita o bloqueio', async () => {
    vi.resetModules();
    process.env.SUPABASE_RPC_SEGREDO = 'segredo-x';
    const { rateLimit } = await import('../api/_ratelimit.js');
    expect(await rateLimit('contato:1.2.3.4', 5, 60000)).toEqual({ ok: false, retryMs: 1000 });
    expect(chamadas[0].corpo).toEqual({ p_chave: 'contato:1.2.3.4', p_limite: 5, p_janela_ms: 60000, p_segredo: 'segredo-x' });
  });
});
