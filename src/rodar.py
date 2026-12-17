"""Ponto de entrada: coleta, modelagem, análises e exportação."""
import argparse
import logging
import sys
from datetime import date

import duckdb

from src import coleta, config, modelagem

log = logging.getLogger("projeto")


def configurar_log() -> None:
    config.PASTA_LOGS.mkdir(exist_ok=True)
    arquivo = logging.FileHandler(config.PASTA_LOGS / "ultima_execucao.txt", "w", "utf-8")
    log.setLevel(logging.INFO)
    for saida in (arquivo, logging.StreamHandler(sys.stdout)):
        saida.setFormatter(logging.Formatter("%(message)s"))
        log.addHandler(saida)


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--fim", type=date.fromisoformat, default=config.ultimo_mes_completo(),
                   help="data final (AAAA-MM-DD); padrão: último mês completo")
    p.add_argument("--sem-coleta", action="store_true", help="usa os dados já baixados")
    a = p.parse_args()
    configurar_log()
    config.BANCO.parent.mkdir(exist_ok=True)
    log.info("Período: %s a %s", config.DATA_INICIO, a.fim)
    with duckdb.connect(str(config.BANCO)) as con:
        try:
            if not a.sem_coleta:
                log.info("Coleta")
                coleta.coletar(con, config.DATA_COLETA, a.fim)
            log.info("Modelagem e análises")
            modelagem.modelar(con, config.DATA_INICIO, a.fim)
            modelagem.exportar(con)
            modelagem.mostrar(con)
        except Exception as erro:
            log.error("\nERRO: %s", erro, exc_info=not isinstance(erro, coleta.FonteIndisponivel))
            return 1
    log.info("\nPRONTO. Resultados em resultados\\ e dados do painel em data\\powerbi\\.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
