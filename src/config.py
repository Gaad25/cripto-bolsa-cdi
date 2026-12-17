"""Parâmetros do projeto em um lugar só."""
from datetime import date, timedelta
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
BANCO = RAIZ / "data" / "cripto_bolsa_cdi.duckdb"
PASTA_SQL = RAIZ / "sql"
PASTA_POWERBI = RAIZ / "data" / "powerbi"
PASTA_RESULTADOS = RAIZ / "resultados"
PASTA_LOGS = RAIZ / "logs"

DATA_INICIO = date(2018, 1, 1)
# Um mês a mais no começo: o retorno do primeiro pregão de 2018 precisa do
# preço do último pregão de 2017.
DATA_COLETA = date(2017, 12, 1)

SERIES_SGS = {12: "CDI (% ao dia)", 1: "Dólar PTAX venda (R$)"}
TICKERS = {"^BVSP": "Ibovespa", "BTC-USD": "Bitcoin", "ETH-USD": "Ethereum"}


def ultimo_mes_completo(hoje: date | None = None) -> date:
    """Último dia do mês anterior ao de hoje."""
    hoje = hoje or date.today()
    return hoje.replace(day=1) - timedelta(days=1)
