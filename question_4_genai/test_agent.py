"""
Quick test script to check if the agent answers prompts correctly.
Run this from the repo root: python question_4_genai/test_agent.py
Or from this folder: python test_agent.py
"""

import pandas as pd
from clinical_trial_data_agent import ClinicalTrialDataAgent, run_query, update_schema_from_dataframe

# Load the dataset
ae_df = pd.read_csv("adae.csv")
print(f"Loaded {len(ae_df)} rows\n")

# Update schema with all unique values
update_schema_from_dataframe(ae_df)

# Create the agent
agent = ClinicalTrialDataAgent(use_mock=True)
print("Agent ready (using mock LLM)\n")

# Test your questions here
print("=" * 60)
print("Test 1: Moderate severity")
print("=" * 60)
run_query(agent, ae_df, "Give me the subjects who had adverse events of moderate severity.")

print("=" * 60)
print("Test 2: Cardiac disorders")
print("=" * 60)
run_query(agent, ae_df, "Which subjects had Cardiac disorders?")

print("=" * 60)
print("Test 3a: AETERM - Specific adverse event term")
print("=" * 60)
run_query(agent, ae_df, "Which subjects had Headache as an adverse event?")

print("=" * 60)
print("Test 3b: AESOC - System organ class")
print("=" * 60)
run_query(agent, ae_df, "Show me subjects with Skin and subcutaneous tissue disorders.")

print("=" * 60)
print("Test 4: Compound query - Headache + Cardiac system")
print("=" * 60)
run_query(agent, ae_df, "List all headache adverse events classified under the cardiac organ system.")
