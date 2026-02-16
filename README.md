# Genentech ADS Programmer Coding Assessment

## Repository structure
- `question_1_sdtm/`: SDTM DS domain creation (R)
- `question_2_adam/`: ADaM ADSL creation (R)
- `question_3_tlg/`: AE summary table + visualizations (R)
- `question_4_genai/`: Clinical trial data agent (Python)

Each question folder contains:
- script(s) in the folder root
- `outputs/` for produced datasets/tables/figures
- `logs/` for run logs showing error-free execution

## How to run (high level)
Run scripts from the repo root.

Examples:
- Q1: `Rscript question_1_sdtm/01_create_ds_domain.R > question_1_sdtm/logs/question_1.log 2>&1`
- Q2: `Rscript question_2_adam/create_adsl.R > question_2_adam/logs/question_2.log 2>&1`
- Q3 table: `Rscript question_3_tlg/01_create_ae_summary_table.R > question_3_tlg/logs/question_3_table.log 2>&1`
- Q3 plots: `Rscript question_3_tlg/02_create_visualizations.R > question_3_tlg/logs/question_3_plots.log 2>&1`
- Q4: `python question_4_genai/clinical_trial_data_agent.py > question_4_genai/logs/question_4.log 2>&1`

### Question 4: Clinical Trial Data Agent
For detailed usage instructions, examples, and API reference, see [`question_4_genai/README.md`](question_4_genai/README.md).

Quick start:
```bash
cd question_4_genai
pip install -r requirements.txt
python test_agent.py
```
