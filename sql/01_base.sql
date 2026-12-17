-- Camada tratada: calendário único, CDI acumulado e registro de falhas.
-- Nenhum preço é preenchido. Pregão sem algum dado sai da base para todos os
-- ativos e fica registrado em qualidade_dados.

CREATE OR REPLACE TABLE stg_cdi AS
SELECT data, valor AS taxa_pct_dia FROM raw_sgs, parametros
WHERE serie = 12 AND valor IS NOT NULL AND data <= data_fim;

CREATE OR REPLACE TABLE stg_ptax AS
SELECT data, valor AS ptax FROM raw_sgs, parametros
WHERE serie = 1 AND valor > 0 AND data <= data_fim;

CREATE OR REPLACE TABLE stg_precos AS
SELECT data,
       max(fechamento) FILTER (ticker = '^BVSP')   AS ibov,
       max(fechamento) FILTER (ticker = 'BTC-USD') AS btc_usd,
       max(fechamento) FILTER (ticker = 'ETH-USD') AS eth_usd
FROM raw_yahoo, parametros
WHERE fechamento > 0 AND NOT isnan(fechamento) AND data <= data_fim
GROUP BY data;

-- Todo pregão do calendário oficial, com o que cada fonte trouxe.
CREATE OR REPLACE TABLE stg_pregoes AS
SELECT c.data, p.ibov, p.btc_usd, p.eth_usd, d.ptax,
       p.ibov IS NOT NULL AND p.btc_usd IS NOT NULL
         AND p.eth_usd IS NOT NULL AND d.ptax IS NOT NULL AS completo
FROM raw_calendario_b3 c
LEFT JOIN stg_precos p USING (data)
LEFT JOIN stg_ptax d USING (data)
CROSS JOIN parametros
WHERE c.data <= data_fim;

-- Data-base: último pregão completo antes do início. Vale 1 em todos os índices.
CREATE OR REPLACE TABLE data_base AS
SELECT max(data) AS data_base FROM stg_pregoes, parametros
WHERE completo AND data < data_inicio;

-- CDI acumulado no calendário do próprio CDI, antes de olhar para os pregões.
-- A taxa do dia D rende de D até o dia útil seguinte.
CREATE OR REPLACE TABLE cdi_acumulado AS
SELECT data, taxa_pct_dia,
       exp(sum(ln(1 + taxa_pct_dia / 100)) OVER (ORDER BY data)) AS fator_ate_fim_do_dia
FROM stg_cdi, data_base
WHERE data >= data_base;

-- Uma linha por pregão. O índice do CDI no pregão D junta todas as taxas com
-- data anterior a D, inclusive as de dias em que a B3 fechou e o CDI rendeu.
CREATE OR REPLACE TABLE base_diaria AS
SELECT p.data, p.ibov, p.btc_usd, p.eth_usd, p.ptax,
       p.btc_usd * p.ptax AS btc_brl,
       p.eth_usd * p.ptax AS eth_brl,
       coalesce(c.fator_ate_fim_do_dia, 1) AS cdi
FROM (SELECT s.* FROM stg_pregoes s, data_base
      WHERE completo AND s.data >= data_base) p
ASOF LEFT JOIN cdi_acumulado c ON p.data > c.data
ORDER BY p.data;

-- Registro de falhas, uma linha por ocorrência.
CREATE OR REPLACE TABLE qualidade_dados AS
WITH limites AS (SELECT data_base, data_fim FROM data_base, parametros),
pregoes AS (SELECT p.* FROM stg_pregoes p, limites WHERE p.data >= data_base),
dias AS (SELECT unnest(generate_series(data_base::TIMESTAMP, data_fim::TIMESTAMP,
                                       INTERVAL 1 DAY))::DATE AS data FROM limites),
variacao AS (
    SELECT data, ibov / lag(ibov) OVER w - 1 AS ibov,
           btc_usd / lag(btc_usd) OVER w - 1 AS btc,
           eth_usd / lag(eth_usd) OVER w - 1 AS eth
    FROM base_diaria WINDOW w AS (ORDER BY data))
SELECT 'Pregão sem Ibovespa' AS verificacao, data, 'Pregão excluído para todos os ativos' AS tratamento
FROM pregoes WHERE ibov IS NULL
UNION ALL SELECT 'Pregão sem Bitcoin', data, 'Pregão excluído para todos os ativos'
FROM pregoes WHERE btc_usd IS NULL
UNION ALL SELECT 'Pregão sem Ethereum', data, 'Pregão excluído para todos os ativos'
FROM pregoes WHERE eth_usd IS NULL
UNION ALL SELECT 'Pregão sem PTAX', data, 'Pregão excluído para todos os ativos'
FROM pregoes WHERE ptax IS NULL
UNION ALL SELECT 'Pregão sem taxa CDI', data, 'Só registrado: não houve taxa nesse dia'
FROM pregoes ANTI JOIN stg_cdi USING (data)
UNION ALL SELECT 'Ibovespa fora do calendário B3', p.data, 'Preço ignorado'
FROM stg_precos p, limites
WHERE p.ibov IS NOT NULL AND p.data >= data_base
  AND p.data NOT IN (SELECT data FROM raw_calendario_b3)
UNION ALL SELECT 'PTAX publicada em dia sem CDI', d.data, 'Só registrado: possível falha no CDI'
FROM stg_ptax d, limites
WHERE d.data >= data_base AND d.data NOT IN (SELECT data FROM stg_cdi)
UNION ALL SELECT 'CDI em dia sem PTAX', c.data, 'Só registrado: CDI contado normalmente'
FROM stg_cdi c, limites
WHERE c.data >= data_base AND c.data NOT IN (SELECT data FROM stg_ptax)
UNION ALL SELECT 'Dia corrido sem Bitcoin', data, 'Só afeta a comparação de 7 dias'
FROM dias LEFT JOIN stg_precos USING (data) WHERE btc_usd IS NULL
UNION ALL SELECT 'Dia corrido sem Ethereum', data, 'Só afeta a comparação de 7 dias'
FROM dias LEFT JOIN stg_precos USING (data) WHERE eth_usd IS NULL
UNION ALL SELECT 'Ibovespa repetido do pregão anterior', data, 'Mantido e registrado'
FROM variacao WHERE ibov = 0
UNION ALL SELECT 'Variação diária suspeita (Ibovespa 20%, cripto 50%)', data, 'Mantida e registrada'
FROM variacao WHERE abs(ibov) > 0.20 OR abs(btc) > 0.50 OR abs(eth) > 0.50;

-- Contagem com zeros explícitos: "não achei falha" também é informação.
CREATE OR REPLACE TABLE qualidade_resumo AS
SELECT v.verificacao, count(q.data) AS ocorrencias,
       min(q.data) AS primeira, max(q.data) AS ultima, any_value(q.tratamento) AS tratamento
FROM (VALUES (1, 'Pregão sem Ibovespa'), (2, 'Pregão sem Bitcoin'), (3, 'Pregão sem Ethereum'),
             (4, 'Pregão sem PTAX'), (5, 'Pregão sem taxa CDI'),
             (6, 'Ibovespa fora do calendário B3'), (7, 'PTAX publicada em dia sem CDI'),
             (8, 'CDI em dia sem PTAX'), (9, 'Dia corrido sem Bitcoin'),
             (10, 'Dia corrido sem Ethereum'), (11, 'Ibovespa repetido do pregão anterior'),
             (12, 'Variação diária suspeita (Ibovespa 20%, cripto 50%)')) v(ordem, verificacao)
LEFT JOIN qualidade_dados q USING (verificacao)
GROUP BY v.ordem, v.verificacao ORDER BY v.ordem;
