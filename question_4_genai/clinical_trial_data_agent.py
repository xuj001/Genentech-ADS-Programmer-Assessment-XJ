"""
Clinical Trial Data Agent: maps natural language questions to pandas filters on AE data.
Uses an LLM (or mock) to parse questions into target_column + filter_value, then executes on the dataframe.
"""

import json
import os
import re
from pathlib import Path

import pandas as pd
from dotenv import load_dotenv

load_dotenv()

# 1. Schema Definition – describe AE columns for the LLM
# Base descriptions; later we enrich with all unique values from the dataset.
BASE_SCHEMA_DESCRIPTIONS = {
    "AESEV": "Severity or intensity of the AE (e.g., MILD, MODERATE, SEVERE).",
    "AETERM": "Reported / verbatim AE term or specific condition (e.g., Headache, Nausea, Erythema).",
    "AEDECOD": "Dictionary-coded preferred term (standardized AE term).",
    "AESOC": "System organ class / body system (e.g., Cardiac disorders, Skin, Gastrointestinal).",
    "AEBODSYS": "Body system (similar to AESOC).",
    "AEREL": "Relationship to treatment (e.g., RELATED, NOT RELATED, PROBABLE, POSSIBLE, REMOTE, NONE).",
    "AEOUT": "Outcome (e.g., RECOVERED/RESOLVED, NOT RECOVERED/NOT RESOLVED).",
    "AESER": "Serious AE flag (Y/N).",
    "USUBJID": "Unique subject identifier.",
}

# This dict is what the LLM actually sees in the prompt. It will be updated
# at runtime with full unique values from the loaded AE dataset.
AE_SCHEMA = BASE_SCHEMA_DESCRIPTIONS.copy()


def update_schema_from_dataframe(ae_df: pd.DataFrame) -> None:
    """Make schema as comprehensive as possible by including all unique values for each AE column."""
    global AE_SCHEMA
    new_schema: dict[str, str] = {}
    for col, base_desc in BASE_SCHEMA_DESCRIPTIONS.items():
        if col in ae_df.columns:
            uniques = (
                ae_df[col]
                .dropna()
                .astype(str)
                .unique()
                .tolist()
            )
            uniques_sorted = sorted(uniques)
            if uniques_sorted:
                values_str = ", ".join(uniques_sorted)
                new_schema[col] = f"{base_desc} Possible values in this dataset: {values_str}."
            else:
                new_schema[col] = base_desc
        else:
            new_schema[col] = f"{base_desc} (column not present in this dataset)."
    AE_SCHEMA = new_schema

# Columns we allow filtering on (subset of schema that exists in adae and is useful for filters)
FILTERABLE_COLUMNS = list(BASE_SCHEMA_DESCRIPTIONS.keys())


def _schema_for_prompt() -> str:
    """One-line per column for the LLM prompt."""
    return "\n".join(f"  - {col}: {desc}" for col, desc in AE_SCHEMA.items())


def _build_parse_prompt(question: str) -> str:
    return f"""You are a clinical data assistant. Given a question about adverse events (AE), output exactly one JSON object with two keys: "target_column" and "filter_value".

Schema of available columns (use these exact names for target_column):
{_schema_for_prompt()}

Rules:
- For severity/intensity questions -> use AESEV; value like MILD, MODERATE, or SEVERE.
- For a specific condition or AE name (e.g. Headache, Erythema) -> use AETERM or AEDECOD.
- For body system (e.g. Cardiac, Skin, Gastrointestinal) -> use AESOC or AEBODSYS.
- For relationship to drug -> use AEREL.
- For outcome -> use AEOUT.
- Extract the filter_value from the user question; use the exact wording or standard value (e.g. MODERATE not "moderate severity").
- Output only valid JSON, no markdown or extra text.

User question: {question}

JSON output:"""


def _mock_llm_parse(question: str) -> dict:
    """Fallback when no API key: simple heuristic so demo runs. Mapping guidance is in prompt; this only simulates LLM output."""
    q = question.lower()
    filters = []
    
    # Check for compound queries (multiple distinct conditions)
    # Detect AETERM conditions (specific AE terms)
    if "headache" in q:
        filters.append({"target_column": "AETERM", "filter_value": "HEADACHE"})
    if "erythema" in q:
        filters.append({"target_column": "AETERM", "filter_value": "ERYTHEMA"})
    
    # Detect AESOC conditions (body systems) - use word boundaries to avoid false matches
    if ("cardiac" in q or "heart" in q) and ("disorder" in q or "system" in q or "organ" in q):
        filters.append({"target_column": "AESOC", "filter_value": "CARDIAC"})
    elif "cardiac" in q or "heart" in q:
        filters.append({"target_column": "AESOC", "filter_value": "CARDIAC"})
    
    if "skin" in q and ("disorder" in q or "system" in q or "tissue" in q):
        filters.append({"target_column": "AESOC", "filter_value": "SKIN"})
    elif "skin" in q:
        filters.append({"target_column": "AESOC", "filter_value": "SKIN"})
    
    if "gastrointestinal" in q:
        filters.append({"target_column": "AESOC", "filter_value": "GASTROINTESTINAL"})
    
    # Detect AESEV conditions (severity) - prioritize if severity/intensity mentioned
    if "severity" in q or "intensity" in q:
        for level in ("SEVERE", "MODERATE", "MILD"):
            if level.lower() in q:
                filters.append({"target_column": "AESEV", "filter_value": level})
                break
        if not any("AESEV" in str(f.get("target_column", "")) for f in filters):
            filters.append({"target_column": "AESEV", "filter_value": "MODERATE"})
    elif "mild" in q or "moderate" in q or "severe" in q:
        for level in ("SEVERE", "MODERATE", "MILD"):
            if level.lower() in q:
                filters.append({"target_column": "AESEV", "filter_value": level})
                break
    
    # Only return compound query if multiple DISTINCT conditions detected
    # (e.g., both AETERM and AESOC, or AESEV and AESOC, etc.)
    if len(filters) > 1:
        # Check if filters are for different column types (not duplicates)
        unique_cols = set(f["target_column"] for f in filters)
        if len(unique_cols) > 1:
            return {"filters": filters}
    
    # Single filter: return backward-compatible format
    if len(filters) == 1:
        return filters[0]
    
    # Default: treat as AE term search
    return {"target_column": "AETERM", "filter_value": question.strip()}


def _extract_json(text: str) -> dict:
    """Pull a single JSON object from LLM output (handles markdown code blocks)."""
    text = text.strip()
    # Drop markdown code fence if present
    if "```" in text:
        match = re.search(r"```(?:json)?\s*(\{.*?\})\s*```", text, re.DOTALL)
        if match:
            text = match.group(1)
    match = re.search(r"\{[^{}]*\}", text)
    if match:
        return json.loads(match.group(0))
    return json.loads(text)


class ClinicalTrialDataAgent:
    """
    Parses natural language questions into (target_column, filter_value) and executes on an AE dataframe.
    Uses mock parser by default (no API key needed). Set use_mock=False and OPENAI_API_KEY to use real LLM.
    """

    # 2. LLM Implementation – wrap real/mocked LLM that returns JSON plan
    def __init__(self, api_key: str | None = None, use_mock: bool = True):
        self._use_mock = use_mock
        self._llm = None
        if not use_mock:
            key = api_key or os.getenv("OPENAI_API_KEY")
            if key:
                try:
                    from langchain_openai import ChatOpenAI
                    self._llm = ChatOpenAI(model="gpt-4o-mini", api_key=key, temperature=0)
                except Exception:
                    pass
        # If no LLM (mock mode or init failed), we use _mock_llm_parse in parse_question

    def parse_question(self, question: str) -> dict:
        """
        Returns a dict with exactly target_column and filter_value.
        Uses LLM when available; otherwise mock. Validates keys before returning.
        """
        if not question or not question.strip():
            return {"target_column": "AESEV", "filter_value": "MILD"}

        if self._llm:
            prompt = _build_parse_prompt(question)
            response = self._llm.invoke(prompt)
            text = response.content if hasattr(response, "content") else str(response)
            try:
                out = _extract_json(text)
            except json.JSONDecodeError:
                out = _mock_llm_parse(question)
        else:
            out = _mock_llm_parse(question)

        # Handle compound query format (multiple filters)
        if "filters" in out and isinstance(out["filters"], list):
            # Validate and clean filters
            cleaned_filters = []
            for f in out["filters"]:
                if "target_column" in f and "filter_value" in f:
                    cleaned_filters.append({
                        "target_column": str(f["target_column"]).strip(),
                        "filter_value": str(f["filter_value"]).strip()
                    })
            if cleaned_filters:
                return {"filters": cleaned_filters}
        
        # Single filter format (backward compatible)
        # Enforce required keys
        if "target_column" not in out:
            out["target_column"] = "AETERM"
        if "filter_value" not in out:
            out["filter_value"] = question.strip()
        return {"target_column": str(out["target_column"]).strip(), "filter_value": str(out["filter_value"]).strip()}

    # 3. Execution – take LLM JSON and apply pandas filter
    def execute(self, ae_df: pd.DataFrame, llm_json: dict) -> pd.DataFrame:
        """
        Applies filter(s) from llm_json to ae_df.
        Supports both single filter: {"target_column": "...", "filter_value": "..."}
        and compound filters: {"filters": [{"target_column": "...", "filter_value": "..."}, ...]}
        Multiple filters are combined with AND logic.
        """
        if ae_df is None or ae_df.empty:
            return pd.DataFrame()

        # Check for compound query format
        if "filters" in llm_json and isinstance(llm_json["filters"], list):
            # Apply multiple filters with AND logic
            result = ae_df.copy()
            for filter_item in llm_json["filters"]:
                target = filter_item.get("target_column")
                value = filter_item.get("filter_value")
                if not target or value is None or (isinstance(value, str) and not value.strip()):
                    continue
                
                if target not in result.columns:
                    continue
                
                col = result[target]
                if pd.api.types.is_numeric_dtype(col):
                    try:
                        val_num = float(value)
                        mask = col == val_num
                    except (ValueError, TypeError):
                        mask = col.astype(str).str.contains(re.escape(str(value)), case=False, na=False)
                else:
                    mask = col.astype(str).str.contains(re.escape(str(value)), case=False, na=False)
                result = result.loc[mask].copy()
            return result
        
        # Single filter (backward compatible)
        target = llm_json.get("target_column")
        value = llm_json.get("filter_value")
        if not target or value is None or (isinstance(value, str) and not value.strip()):
            return pd.DataFrame()

        if target not in ae_df.columns:
            # Fallback to a safe column to avoid crashing
            if "AETERM" in ae_df.columns:
                target = "AETERM"
            else:
                return pd.DataFrame()

        col = ae_df[target]
        if pd.api.types.is_numeric_dtype(col):
            try:
                val_num = float(value)
                mask = col == val_num
            except (ValueError, TypeError):
                mask = col.astype(str).str.contains(re.escape(str(value)), case=False, na=False)
        else:
            # Object/string: case-insensitive contains, treat NA as not matching
            mask = col.astype(str).str.contains(re.escape(str(value)), case=False, na=False)
        return ae_df.loc[mask].copy()


def run_query(agent: ClinicalTrialDataAgent, ae_df: pd.DataFrame, question: str) -> None:
    """Parse question, execute, and print JSON plan plus unique subject count and IDs."""
    plan = agent.parse_question(question)
    print(f"  Plan: {json.dumps(plan, indent=2)}")
    result = agent.execute(ae_df, plan)
    n_rows = len(result)
    unique_subjects = result["USUBJID"].dropna().unique().tolist() if "USUBJID" in result.columns else []
    n_subjects = len(unique_subjects)
    print(f"  Rows: {n_rows}  |  Unique subjects: {n_subjects}")
    print(f"  USUBJIDs: {unique_subjects[:20]}{' ...' if len(unique_subjects) > 20 else ''}")
    print()


def run_checks(ae_df: pd.DataFrame) -> bool:
    """
    Verify parse_question and execute against expected results.
    Returns True if all checks pass.
    """
    # Make sure schema reflects all unique AE values before testing
    update_schema_from_dataframe(ae_df)
    agent = ClinicalTrialDataAgent(use_mock=True)
    ok = True

    # 1) parse_question returns required keys
    plan = agent.parse_question("Moderate severity")
    if set(plan.keys()) != {"target_column", "filter_value"}:
        print(f"  FAIL: parse_question should return target_column and filter_value, got {list(plan.keys())}")
        ok = False
    else:
        print("  OK: parse_question returns target_column and filter_value")

    # 2) Known question -> expected column/value (mock: "Moderate severity" -> AESEV, MODERATE)
    if plan.get("target_column") != "AESEV" or plan.get("filter_value") != "MODERATE":
        print(f"  FAIL: expected AESEV / MODERATE, got {plan.get('target_column')} / {plan.get('filter_value')}")
        ok = False
    else:
        print("  OK: 'Moderate severity' -> AESEV, MODERATE")

    # 3) execute row count matches manual pandas filter
    result = agent.execute(ae_df, plan)
    manual = ae_df.loc[ae_df["AESEV"].astype(str).str.upper().str.contains("MODERATE", na=False)]
    if len(result) != len(manual):
        print(f"  FAIL: execute returned {len(result)} rows, manual filter has {len(manual)}")
        ok = False
    else:
        print(f"  OK: execute row count matches manual filter ({len(result)} rows)")

    # 4) Unique USUBJID count is consistent
    n_unique = result["USUBJID"].nunique() if "USUBJID" in result.columns else 0
    n_unique_manual = manual["USUBJID"].nunique()
    if n_unique != n_unique_manual:
        print(f"  FAIL: unique subjects {n_unique} vs expected {n_unique_manual}")
        ok = False
    else:
        print(f"  OK: unique subjects count correct ({n_unique})")

    return ok


def main() -> None:
    # Load adae from same directory as this script
    script_dir = Path(__file__).resolve().parent
    adae_path = script_dir / "adae.csv"
    if not adae_path.exists():
        print(f"Missing {adae_path}")
        return
    ae_df = pd.read_csv(adae_path)
    print(f"Loaded adae: {ae_df.shape[0]} rows, {ae_df.shape[1]} columns\n")

    # Refresh schema now that we know all unique AE values in this dataset
    update_schema_from_dataframe(ae_df)

    
    # Run Verification Check 
    print("--- Checking parse_question & execute ---")
    if run_checks(ae_df):
        print("All checks passed.\n")
    else:
        print("Some checks failed.\n")

    agent = ClinicalTrialDataAgent(use_mock=True)  # No API key needed
    print("Using LLM: mock\n")

    print("Query 1: Give me the subjects who had Adverse events of Moderate severity.")
    run_query(agent, ae_df, "Give me the subjects who had Adverse events of Moderate severity.")

    print("Query 2: Which subjects had Cardiac disorders?")
    run_query(agent, ae_df, "Which subjects had Cardiac disorders?")

    print("Query 3: Show me ubjects with Erythema.")
    run_query(agent, ae_df, "Subjects with Erythema.")



if __name__ == "__main__":
    main()
    
