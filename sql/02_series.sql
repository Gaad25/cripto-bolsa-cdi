-- Todas as séries no mesmo formato: um índice que vale 1 na data-base.
-- Assim cada métrica é escrita uma vez e vale para ativos e carteiras.

-- Carteiras com rebalanceamento no último pregão de cada mês.
-- Dentro do mês os pesos flutuam; no mês seguinte voltam ao alvo.
CREATE OR REPLACE TABLE carteiras_diario AS
WITH marcada AS (
    SELECT data, cdi, btc_brl, date_trunc('month', data)::DATE AS mes FROM base_diaria),
fim_mes AS (
    SELECT mes, max(data) AS data,
           arg_max(cdi, data) AS cdi, arg_max(btc_brl, data) AS btc FROM marcada GROUP BY mes),
inicial AS (
    SELECT arg_min(cdi, data) AS cdi0, arg_min(btc_brl, data) AS btc0 FROM base_diaria),
referencia AS (   -- preços do último rebalanceamento antes do mês; no primeiro, os da data-base
    SELECT mes, coalesce(lag(cdi) OVER (ORDER BY mes), cdi0) AS cdi_ref,
           coalesce(lag(btc) OVER (ORDER BY mes), btc0) AS btc_ref FROM fim_mes, inicial),
pesos(serie, peso_btc) AS (
    VALUES ('100% CDI', 0.0), ('95% CDI / 5% Bitcoin', 0.05), ('90% CDI / 10% Bitcoin', 0.10)),
crescimento AS (
    SELECT w.serie, m.data, m.mes,
           (1 - w.peso_btc) * m.cdi / r.cdi_ref + w.peso_btc * m.btc_brl / r.btc_ref AS g
    FROM marcada m JOIN referencia r USING (mes) CROSS JOIN pesos w),
meses AS (
    SELECT serie, mes, arg_max(g, data) AS g_mes FROM crescimento GROUP BY serie, mes),
acumulado AS (
    SELECT serie, mes,
           coalesce(exp(sum(ln(g_mes)) OVER (PARTITION BY serie ORDER BY mes
                        ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING)), 1) AS antes
    FROM meses)
SELECT c.data, c.serie, a.antes * c.g AS indice
FROM crescimento c JOIN acumulado a USING (serie, mes);

CREATE OR REPLACE TABLE dim_serie AS
SELECT * FROM (VALUES
    (1, 'CDI', 'Ativo'), (2, 'Ibovespa', 'Ativo'), (3, 'Bitcoin', 'Ativo'), (4, 'Ethereum', 'Ativo'),
    (5, '100% CDI', 'Carteira'), (6, '95% CDI / 5% Bitcoin', 'Carteira'),
    (7, '90% CDI / 10% Bitcoin', 'Carteira'),
    (8, 'Dólar', 'Referência'), (9, 'Bitcoin em US$', 'Referência'),
    (10, 'Ethereum em US$', 'Referência')) t(ordem, serie, tipo);

CREATE OR REPLACE TABLE fato_diario AS
WITH longo AS (
    SELECT data, serie, preco FROM base_diaria
    CROSS JOIN LATERAL (VALUES ('CDI', cdi), ('Ibovespa', ibov), ('Bitcoin', btc_brl),
        ('Ethereum', eth_brl), ('Dólar', ptax), ('Bitcoin em US$', btc_usd),
        ('Ethereum em US$', eth_usd)) v(serie, preco)
    UNION ALL SELECT data, serie, indice FROM carteiras_diario),
indices AS (
    SELECT data, serie, preco / first_value(preco) OVER (PARTITION BY serie ORDER BY data) AS indice
    FROM longo),
retornos AS (
    SELECT *, indice / lag(indice) OVER (PARTITION BY serie ORDER BY data) - 1 AS retorno,
           -- round: ruído de ponto flutuante não pode virar queda
           round(indice / max(indice) OVER (PARTITION BY serie ORDER BY data) - 1, 12) AS drawdown
    FROM indices),
com_cdi AS (
    SELECT r.*, c.retorno AS retorno_cdi
    FROM retornos r JOIN (SELECT data, retorno FROM retornos WHERE serie = 'CDI') c USING (data))
SELECT data, serie, indice, retorno, retorno_cdi, retorno - retorno_cdi AS excesso, drawdown,
       -- Volatilidade móvel: em branco até completar 60 retornos.
       CASE WHEN count(retorno) OVER j = 60
            THEN stddev_samp(retorno) OVER j * sqrt(252) END AS vol_60d
FROM com_cdi
WINDOW j AS (PARTITION BY serie ORDER BY data ROWS BETWEEN 59 PRECEDING AND CURRENT ROW);
