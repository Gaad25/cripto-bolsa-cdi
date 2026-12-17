@echo off
rem Prepara o ambiente, testa, coleta e calcula tudo. Pode rodar de novo sem duplicar dados.
setlocal
cd /d "%~dp0"
set PYTHONUTF8=1
if not exist .venv\Scripts\python.exe (
    echo [1/4] Criando ambiente virtual...
    py -3.12 -m venv .venv || python -m venv .venv || goto erro
)
set PY=.venv\Scripts\python.exe
echo [2/4] Instalando bibliotecas...
%PY% -m pip install -q -r requirements.txt || goto erro
echo [3/4] Rodando os testes...
%PY% -m pytest -q || goto erro
echo [4/4] Coletando e calculando...
%PY% -m src.rodar %* || goto erro
echo.
pause
exit /b 0
:erro
echo.
echo Algo falhou. A mensagem esta logo acima e em logs\ultima_execucao.txt.
pause
exit /b 1
