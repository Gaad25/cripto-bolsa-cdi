-- Tabelas exportadas para o Power BI. O painel calcula as métricas em DAX sobre
-- pbi_fato_diario; pbi_conferencia traz os valores do SQL para comparar.

CREATE OR REPLACE TABLE pbi_dim_data AS
SELECT d::DATE AS data, year(d)::BIGINT AS ano, month(d)::BIGINT AS mes
FROM (SELECT unnest(generate_series(min(data)::TIMESTAMP, max(data)::TIMESTAMP, INTERVAL 1 DAY)) AS d
      FROM base_diaria) ORDER BY d;

CREATE OR REPLACE TABLE pbi_dim_serie AS
SELECT ordem::BIGINT AS ordem, serie, tipo FROM dim_serie WHERE tipo <> 'Referência' ORDER BY ordem;

CREATE OR REPLACE TABLE pbi_fato_diario AS
SELECT f.data, f.serie, f.indice, f.retorno, f.excesso, f.drawdown, f.vol_60d
FROM fato_diario f SEMI JOIN pbi_dim_serie USING (serie) ORDER BY f.serie, f.data;

CREATE OR REPLACE TABLE pbi_janelas AS
SELECT data, serie, retorno_12m, cdi_12m, superou_cdi::BIGINT AS superou_cdi
FROM fato_janelas SEMI JOIN pbi_dim_serie USING (serie) ORDER BY serie, data;

CREATE OR REPLACE TABLE pbi_correlacao_movel AS
SELECT data, par, correlacao FROM fato_correlacao_movel ORDER BY par, data;

CREATE OR REPLACE TABLE pbi_correlacao AS
SELECT ordem::BIGINT AS ordem, periodo, observacoes::BIGINT AS observacoes,
       ibovespa_bitcoin, ibovespa_ethereum, bitcoin_ethereum FROM an_correlacao;

CREATE OR REPLACE TABLE pbi_cambio AS
SELECT serie, retorno_usd, variacao_dolar, retorno_brl, parcela_cambio_log FROM an_cambio;

CREATE OR REPLACE TABLE pbi_conferencia AS
SELECT r.serie, r.retorno_acumulado, r.retorno_anualizado, r.vol_anualizada, r.sharpe,
       d.drawdown_max, d.data_topo, d.data_fundo, d.data_recuperacao,
       d.dias_queda::BIGINT AS dias_queda, d.dias_recuperacao::BIGINT AS dias_recuperacao,
       j.pct_superou_cdi
FROM an_resumo r JOIN an_drawdown d USING (serie) LEFT JOIN an_janelas j USING (serie)
SEMI JOIN pbi_dim_serie USING (serie);
