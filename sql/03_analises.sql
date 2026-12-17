-- As 7 análises. Anualização sempre com 252 pregões.

-- 1, 2 e 5. Retorno, volatilidade e Sharpe.
CREATE OR REPLACE TABLE an_resumo AS
SELECT d.ordem, d.serie, d.tipo,
       count(f.retorno) AS pregoes,
       arg_max(f.indice, f.data) - 1 AS retorno_acumulado,
       pow(arg_max(f.indice, f.data), 252.0 / count(f.retorno)) - 1 AS retorno_anualizado,
       stddev_samp(f.retorno) * sqrt(252) AS vol_anualizada,
       -- Sharpe: média do excesso diário sobre o CDI dividida pelo desvio desse excesso.
       -- Sem excesso (o próprio CDI) a conta não existe e fica em branco.
       CASE WHEN stddev_samp(f.excesso) > 1e-9
            THEN avg(f.excesso) / stddev_samp(f.excesso) * sqrt(252) END AS sharpe
FROM fato_diario f JOIN dim_serie d USING (serie)
GROUP BY ALL ORDER BY d.ordem;

-- Câmbio: (1 + R$) = (1 + US$) x (1 + dólar). Em logaritmo os efeitos somam,
-- o que permite dizer que parte do resultado veio do câmbio.
CREATE OR REPLACE TABLE an_cambio AS
WITH f AS (SELECT serie, retorno_acumulado AS r FROM an_resumo)
SELECT b.serie, u.r AS retorno_usd, d.r AS variacao_dolar, b.r AS retorno_brl,
       b.r - u.r AS diferenca_brl_usd,
       ln(1 + d.r) / ln(1 + b.r) AS parcela_cambio_log
FROM f b JOIN f u ON u.serie = b.serie || ' em US$' JOIN f d ON d.serie = 'Dólar';

-- 3. Maior queda, do topo ao fundo, e recuperação.
CREATE OR REPLACE TABLE an_drawdown AS
WITH fundo AS (
    SELECT serie, min(drawdown) AS drawdown_max, arg_min(data, (drawdown, data)) AS data_fundo
    FROM fato_diario GROUP BY serie),
topo AS (
    SELECT f.serie, max(f.data) AS data_topo
    FROM fato_diario f JOIN fundo b USING (serie)
    WHERE f.data <= b.data_fundo AND f.drawdown = 0 GROUP BY f.serie),
recuperacao AS (
    SELECT f.serie, min(f.data) AS data_recuperacao
    FROM fato_diario f JOIN fundo b USING (serie)
    WHERE f.data > b.data_fundo AND f.drawdown = 0 GROUP BY f.serie)
SELECT d.ordem, d.serie, d.tipo, b.drawdown_max,
       CASE WHEN b.drawdown_max < 0 THEN t.data_topo END AS data_topo,
       CASE WHEN b.drawdown_max < 0 THEN b.data_fundo END AS data_fundo,
       CASE WHEN b.drawdown_max < 0 THEN r.data_recuperacao END AS data_recuperacao,
       CASE WHEN b.drawdown_max < 0 THEN b.data_fundo - t.data_topo END AS dias_queda,
       CASE WHEN b.drawdown_max < 0 THEN r.data_recuperacao - b.data_fundo END AS dias_recuperacao,
       CASE WHEN b.drawdown_max = 0 THEN 'Sem queda'
            WHEN r.data_recuperacao IS NULL THEN 'Não recuperou até a data final'
            ELSE 'Recuperou' END AS situacao
FROM fundo b JOIN topo t USING (serie) LEFT JOIN recuperacao r USING (serie)
JOIN dim_serie d USING (serie) ORDER BY d.ordem;

-- Comparação: cripto com fins de semana e feriados. Nesses dias usa a última
-- PTAX publicada, só nesta tabela.
CREATE OR REPLACE TABLE an_drawdown_7dias AS
WITH precos AS (
    SELECT p.data, p.btc_usd * d.ptax AS btc, p.eth_usd * d.ptax AS eth
    FROM (SELECT s.* FROM stg_precos s, data_base WHERE s.data >= data_base) p
    ASOF JOIN stg_ptax d ON p.data >= d.data),
longo AS (
    SELECT data, serie, preco FROM precos
    CROSS JOIN LATERAL (VALUES ('Bitcoin', btc), ('Ethereum', eth)) v(serie, preco)
    WHERE preco IS NOT NULL),
quedas AS (
    SELECT *, preco / max(preco) OVER (PARTITION BY serie ORDER BY data) - 1 AS dd FROM longo)
SELECT q.serie, min(q.dd) AS drawdown_7dias, arg_min(q.data, q.dd) AS data_fundo_7dias,
       any_value(a.drawdown_max) AS drawdown_pregoes
FROM quedas q JOIN an_drawdown a USING (serie) GROUP BY q.serie ORDER BY q.serie;

-- 4. Correlação. O CDI fica fora: quase não varia de um dia para o outro.
CREATE OR REPLACE TABLE retornos_largo AS
SELECT data, max(retorno) FILTER (serie = 'Ibovespa') AS ibov,
       max(retorno) FILTER (serie = 'Bitcoin') AS btc,
       max(retorno) FILTER (serie = 'Ethereum') AS eth
FROM fato_diario WHERE retorno IS NOT NULL GROUP BY data;

CREATE OR REPLACE TABLE retornos_semanais AS
WITH s AS (
    SELECT date_trunc('week', data) AS semana, arg_max(ibov, data) AS ibov,
           arg_max(btc_brl, data) AS btc, arg_max(eth_brl, data) AS eth
    FROM base_diaria GROUP BY 1)
SELECT semana, ibov / lag(ibov) OVER w - 1 AS ibov, btc / lag(btc) OVER w - 1 AS btc,
       eth / lag(eth) OVER w - 1 AS eth
FROM s WINDOW w AS (ORDER BY semana);

CREATE OR REPLACE TABLE an_correlacao AS
WITH r AS (
    SELECT 1 AS ordem, 'Período todo' AS periodo, ibov, btc, eth FROM retornos_largo
    UNION ALL SELECT 2, 'Março de 2020', ibov, btc, eth FROM retornos_largo
              WHERE date_trunc('month', data) = DATE '2020-03-01'
    UNION ALL SELECT 3, 'Ano de 2022', ibov, btc, eth FROM retornos_largo WHERE year(data) = 2022
    UNION ALL SELECT 4, 'Período todo (semanal)', ibov, btc, eth FROM retornos_semanais
              WHERE ibov IS NOT NULL)
SELECT ordem, periodo, count(*) AS observacoes, corr(ibov, btc) AS ibovespa_bitcoin,
       corr(ibov, eth) AS ibovespa_ethereum, corr(btc, eth) AS bitcoin_ethereum
FROM r GROUP BY ordem, periodo ORDER BY ordem;

CREATE OR REPLACE TABLE fato_correlacao_movel AS
WITH m AS (
    SELECT data, count(*) OVER j AS n, corr(ibov, btc) OVER j AS ib,
           corr(ibov, eth) OVER j AS ie, corr(btc, eth) OVER j AS be
    FROM retornos_largo
    WINDOW j AS (ORDER BY data ROWS BETWEEN 59 PRECEDING AND CURRENT ROW))
SELECT data, par, correlacao FROM m
CROSS JOIN LATERAL (VALUES ('Ibovespa x Bitcoin', ib), ('Ibovespa x Ethereum', ie),
                           ('Bitcoin x Ethereum', be)) v(par, correlacao)
WHERE n = 60;

-- 6. Janelas de 12 meses (252 pregões) em que a série rendeu mais que o CDI.
-- As janelas se sobrepõem: vizinhas repetem quase todos os dias.
CREATE OR REPLACE TABLE fato_janelas AS
WITH j AS (
    SELECT data, serie, indice / lag(indice, 252) OVER (PARTITION BY serie ORDER BY data) - 1 AS ret
    FROM fato_diario)
SELECT j.data, j.serie, j.ret AS retorno_12m, c.ret AS cdi_12m, j.ret > c.ret AS superou_cdi
FROM j JOIN (SELECT data, ret FROM j WHERE serie = 'CDI') c USING (data)
WHERE j.ret IS NOT NULL AND j.serie NOT IN ('CDI', '100% CDI');

CREATE OR REPLACE TABLE an_janelas AS
SELECT d.ordem, d.serie, d.tipo, count(*) AS janelas,
       avg(superou_cdi::INT) AS pct_superou_cdi, min(retorno_12m) AS pior_12m,
       median(retorno_12m) AS mediana_12m, max(retorno_12m) AS melhor_12m
FROM fato_janelas JOIN dim_serie d USING (serie) GROUP BY ALL ORDER BY d.ordem;

-- 7. Carteiras, sem custos nem impostos.
CREATE OR REPLACE TABLE an_carteiras AS
SELECT r.ordem, r.serie, r.retorno_acumulado, r.retorno_anualizado, r.vol_anualizada, r.sharpe,
       w.drawdown_max, w.data_topo, w.data_fundo, w.data_recuperacao, w.situacao
FROM an_resumo r JOIN an_drawdown w USING (serie) WHERE r.tipo = 'Carteira' ORDER BY r.ordem;

-- Apoio: retorno por ano, para ver o peso da data inicial.
CREATE OR REPLACE TABLE an_anual AS
WITH fim AS (
    SELECT serie, year(data) AS ano, arg_max(indice, data) AS indice
    FROM fato_diario GROUP BY ALL),
r AS (SELECT serie, ano, indice / lag(indice) OVER (PARTITION BY serie ORDER BY ano) - 1 AS retorno FROM fim)
SELECT r.ano, d.ordem, r.serie, r.retorno FROM r JOIN dim_serie d USING (serie)
WHERE r.retorno IS NOT NULL ORDER BY r.ano, d.ordem;
