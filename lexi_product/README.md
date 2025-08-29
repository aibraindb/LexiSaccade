# Lexi Product (from scratch)
- **Extractor**: PyMuPDF blocks → semantic typing → fuzzy label links → FIBO grounding
- **Sections**: simple heading/region detection (agent can refine)
- **Entities**: Account/Statement/Address etc. with aspects and bbox links
- **Schema**: predicts a JSON Schema from observed aspects (printable)
- **UI**: Streamlit, left = doc with boxes & links (FIBO-colored), right = chatbot; legend rendered as chips
- **Agent**: heuristic first; optional LLM via LiteLLM (Ollama/OpenAI) to propose schema refinements

## Run UI
conda activate lexi
cd lexi_product
streamlit run app/ui_streamlit.py

## CLI
python -m app.cli extract --pdf samples/sample_statement.pdf --out out.json
python -m app.cli schema --inputs out.json --print
