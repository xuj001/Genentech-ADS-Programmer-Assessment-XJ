# Question 4: Clinical Trial Data Agent

A Generative AI Assistant that translates natural language questions into structured Pandas queries for analyzing adverse event (AE) data.

## Overview

The `ClinicalTrialDataAgent` uses an LLM (or mock parser) to understand natural language questions about adverse events and automatically maps them to the correct dataset columns. For example:
- "Give me subjects with moderate severity" → Filters `AESEV` column for `MODERATE`
- "Which subjects had Cardiac disorders?" → Filters `AESOC` column for `CARDIAC`
- "List all headache adverse events classified under the cardiac organ system" → Compound query filtering both `AETERM` and `AESOC`

## Features

- **Natural Language Processing**: Ask questions in plain English without knowing column names
- **Comprehensive Schema**: Automatically includes all unique values from the dataset
- **Single & Compound Queries**: Supports both simple and multi-condition queries
- **Mock & Real LLM Support**: Works with or without an OpenAI API key
- **Defensive Filtering**: Handles missing values, case-insensitive matching, and edge cases

## Installation

### 1. Install Dependencies

```bash
cd question_4_genai
pip install -r requirements.txt
```

Required packages:
- `pandas` - Data manipulation
- `python-dotenv` - Environment variable management
- `langchain` - LLM framework (optional, for real API)
- `langchain-openai` - OpenAI integration (optional)
- `openai` - OpenAI client (optional)

### 2. (Optional) Set Up OpenAI API Key

If you want to use the real LLM instead of the mock parser:

1. Create a `.env` file in the repo root:
   ```bash
   echo "OPENAI_API_KEY=your-api-key-here" > .env
   ```

2. Or set it as an environment variable:
   ```bash
   export OPENAI_API_KEY=your-api-key-here
   ```

**Note**: The agent works perfectly fine without an API key using the built-in mock parser.

## Quick Start

### Method 1: Run the Demo Script

The easiest way to see the agent in action:

```bash
cd question_4_genai
python test_agent.py
```

This will:
- Load the `adae.csv` dataset
- Run 4 example queries (severity, cardiac disorders, headache, skin disorders, and compound queries)
- Display the JSON plan and results for each query

### Method 2: Use in Your Own Code

```python
import pandas as pd
from clinical_trial_data_agent import ClinicalTrialDataAgent, run_query, update_schema_from_dataframe

# Load your dataset
ae_df = pd.read_csv("adae.csv")

# Update schema with all unique values (recommended)
update_schema_from_dataframe(ae_df)

# Create the agent (uses mock by default, no API key needed)
agent = ClinicalTrialDataAgent(use_mock=True)

# Ask a question
question = "Give me the subjects who had adverse events of moderate severity."
plan = agent.parse_question(question)
print(f"Plan: {plan}")
# Output: {'target_column': 'AESEV', 'filter_value': 'MODERATE'}

# Execute the filter
result = agent.execute(ae_df, plan)
print(f"Found {len(result)} rows")
print(f"Unique subjects: {result['USUBJID'].nunique()}")
```

### Method 3: Use the Helper Function

```python
from clinical_trial_data_agent import ClinicalTrialDataAgent, run_query

ae_df = pd.read_csv("adae.csv")
agent = ClinicalTrialDataAgent(use_mock=True)

# run_query handles everything: parsing, execution, and display
run_query(agent, ae_df, "Which subjects had Cardiac disorders?")
```

## Usage Examples

### Example 1: Filter by Severity

```python
run_query(agent, ae_df, "Give me the subjects who had adverse events of moderate severity.")
```

**Output:**
```
Plan: {
  "target_column": "AESEV",
  "filter_value": "MODERATE"
}
Rows: 378  |  Unique subjects: 136
```

### Example 2: Filter by Body System

```python
run_query(agent, ae_df, "Which subjects had Cardiac disorders?")
```

**Output:**
```
Plan: {
  "target_column": "AESOC",
  "filter_value": "CARDIAC"
}
Rows: 91  |  Unique subjects: 44
```

### Example 3: Filter by Specific AE Term

```python
run_query(agent, ae_df, "Which subjects had Headache as an adverse event?")
```

**Output:**
```
Plan: {
  "target_column": "AETERM",
  "filter_value": "HEADACHE"
}
Rows: 21  |  Unique subjects: 16
```

### Example 4: Compound Query (Multiple Conditions)

```python
run_query(agent, ae_df, "List all headache adverse events classified under the cardiac organ system.")
```

**Output:**
```
Plan: {
  "filters": [
    {
      "target_column": "AETERM",
      "filter_value": "HEADACHE"
    },
    {
      "target_column": "AESOC",
      "filter_value": "CARDIAC"
    }
  ]
}
Rows: 0  |  Unique subjects: 0
```

## Supported Column Types

The agent can filter on these columns:

| Column | Description | Example Questions |
|--------|-------------|-------------------|
| **AESEV** | Severity (MILD, MODERATE, SEVERE) | "moderate severity", "severe events" |
| **AETERM** | Reported AE term | "headache", "erythema", "nausea" |
| **AEDECOD** | Dictionary-coded preferred term | Standardized AE names |
| **AESOC** | System organ class | "cardiac disorders", "skin disorders" |
| **AEBODSYS** | Body system | Similar to AESOC |
| **AEREL** | Relationship to treatment | "related", "not related" |
| **AEOUT** | Outcome | "recovered", "not resolved" |
| **AESER** | Serious flag | "serious adverse events" |

## API Reference

### `ClinicalTrialDataAgent`

Main class for parsing questions and executing filters.

#### `__init__(api_key=None, use_mock=True)`

Create a new agent instance.

- `api_key` (str, optional): OpenAI API key. If not provided, uses `OPENAI_API_KEY` environment variable.
- `use_mock` (bool, default=True): If `True`, uses mock parser (no API key needed). If `False` and API key is set, uses real LLM.

#### `parse_question(question: str) -> dict`

Parse a natural language question into a filter plan.

**Returns:**
- Single filter: `{"target_column": "...", "filter_value": "..."}`
- Compound query: `{"filters": [{"target_column": "...", "filter_value": "..."}, ...]}`

**Example:**
```python
plan = agent.parse_question("moderate severity")
# Returns: {"target_column": "AESEV", "filter_value": "MODERATE"}
```

#### `execute(ae_df: pd.DataFrame, llm_json: dict) -> pd.DataFrame`

Apply the filter plan to the dataframe.

**Parameters:**
- `ae_df`: The adverse events dataframe
- `llm_json`: The output from `parse_question()`

**Returns:** Filtered dataframe

**Example:**
```python
result = agent.execute(ae_df, plan)
```

### Helper Functions

#### `run_query(agent, ae_df, question)`

Convenience function that combines parsing and execution, then prints results.

#### `update_schema_from_dataframe(ae_df)`

Enriches the schema with all unique values from the dataset. Call this after loading your data for best results.

## How It Works

1. **Schema Definition**: The agent maintains a comprehensive schema describing each column and its possible values
2. **Question Parsing**: Uses an LLM (or mock parser) to extract `target_column` and `filter_value` from natural language
3. **Filter Execution**: Applies pandas filters with case-insensitive matching and proper handling of missing values
4. **Result Return**: Returns filtered dataframe with row counts and unique subject IDs

## Testing

Run the built-in test suite:

```bash
python test_agent.py
```

This runs verification checks and example queries to ensure everything works correctly.

## Troubleshooting

### Import Errors

If you see import errors in your IDE:
1. Make sure packages are installed: `pip install -r requirements.txt`
2. Select the correct Python interpreter in Cursor/VS Code: `Cmd+Shift+P` → "Python: Select Interpreter"
3. Choose: `/Users/xuanjiang/miniconda3/bin/python` (or your Python path)

**Note**: These are IDE warnings only. The code runs correctly even if the IDE shows warnings.

### Mock vs Real LLM

- **Mock mode** (default): No API key needed, works offline, handles common queries
- **Real LLM**: Requires `OPENAI_API_KEY`, more accurate parsing, handles complex queries better

To switch to real LLM:
```python
agent = ClinicalTrialDataAgent(use_mock=False)  # Uses OPENAI_API_KEY
```

### Compound Queries Not Working

Make sure your question mentions multiple distinct conditions:
- ✅ "headache AND cardiac" → Works
- ✅ "moderate severity in skin disorders" → Works
- ❌ "moderate" → Single condition only

## File Structure

```
question_4_genai/
├── clinical_trial_data_agent.py  # Main agent implementation
├── test_agent.py                 # Test script with examples
├── requirements.txt              # Python dependencies
├── adae.csv                      # Adverse events dataset
└── README.md                     # This file
```

## Requirements

- Python 3.8+
- pandas
- python-dotenv
- (Optional) langchain, langchain-openai, openai for real LLM support

## License

Part of the Genentech ADS Programmer Assessment.
