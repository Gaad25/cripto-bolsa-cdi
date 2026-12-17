"""Roda os arquivos SQL em ordem e exporta os resultados."""
import logging
from datetime import date

import duckdb

from src import config

log = logging.getLogger("projeto")
ARQUIVOS = ["01_base.sql", "02_series.sql", "03_analises.sql", "04_painel.sql"]
TABELAS_POWERBI = ["pbi_dim_data", "pbi_dim_serie", "pbi_fato_diario", "pbi_janelas",
                   "pbi_correlacao_movel", "pbi_correlacao", "pbi_cambio", "pbi_conferencia"]
TABELAS_RESULTADO = ["an_resumo", "an_cambio", "an_drawdown", "an_drawdown_7dias",
                     "an_correlacao", "an_janelas", "an_carteiras", "an_anual",
                     "qualidade_resumo", "qualidade_dados"]


def modelar(con: duckdb.DuckDBPyConnection, inicio: date, fim: date) -> None:
    con.execute("SET threads = 1")  # somas na mesma ordem: os CSVs não mudam entre execuções
    con.execute("CREATE OR REPLACE TABLE parametros AS SELECT ?::DATE AS data_inicio, "
                "?::DATE AS data_fim", [inicio, fim])
    for nome in ARQUIVOS:
        con.execute((config.PASTA_SQL / nome).read_text(encoding="utf-8"))
    base, n = con.execute("SELECT min(data), count(*) - 1 FROM base_diaria").fetchone()
    if not base or base >= inicio:
        raise RuntimeError("Sem pregão completo antes da data inicial para servir de base.")
    log.info("  Data-base %s, %d retornos diários até %s", base, n, fim)


def exportar(con: duckdb.DuckDBPyConnection) -> None:
    config.PASTA_POWERBI.mkdir(parents=True, exist_ok=True)
    config.PASTA_RESULTADOS.mkdir(exist_ok=True)
    for t in TABELAS_POWERBI:
        destino = (config.PASTA_POWERBI / f"{t}.parquet").as_posix()
        con.execute(f"COPY {t} TO '{destino}' (FORMAT parquet)")
    for t in TABELAS_RESULTADO:
        destino = (config.PASTA_RESULTADOS / f"{t}.csv").as_posix()
        con.execute(f"COPY {t} TO '{destino}' (HEADER)")


def mostrar(con: duckdb.DuckDBPyConnection) -> None:
    consultas = {
        "Qualidade dos dados": "SELECT verificacao, ocorrencias, primeira, ultima FROM qualidade_resumo",
        "Retorno, volatilidade e Sharpe": """SELECT serie, round(100 * retorno_acumulado, 1) AS "acum %",
            round(100 * retorno_anualizado, 2) AS "ao ano %", round(100 * vol_anualizada, 1) AS "vol %",
            round(sharpe, 2) AS sharpe FROM an_resumo""",
        "Maior queda": """SELECT serie, round(100 * drawdown_max, 1) AS "queda %", data_topo, data_fundo,
            data_recuperacao, dias_recuperacao FROM an_drawdown""",
    }
    for titulo, sql in consultas.items():
        log.info("\n%s\n%s", titulo, con.execute(sql).df().to_string(index=False))
