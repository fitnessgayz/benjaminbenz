"use strict";

window.GRUNTR_PARQ_GROUPS = [
  { title: "Readiness", fields: [
    { key: "heart_condition", label: "Has your doctor ever said that you have a heart condition and that you should only perform physical activity recommended by a doctor?", choices: ["Yes", "No"] },
    { key: "chest_pain_activity", label: "Do you feel pain in your chest when you perform physical activity?", choices: ["Yes", "No"] },
    { key: "chest_pain_rest", label: "In the past month, have you had chest pain when you were not performing any physical activity?", choices: ["Yes", "No", "Maybe"] },
    { key: "bone_joint_problem", label: "Do you have a bone or joint problem that could be made worse by a change in your physical activity?", choices: ["Yes", "No", "Maybe"] },
    { key: "other_activity_reason", label: "Do you know of any other reason why you should not engage in physical activity?", choices: ["Yes", "No", "Maybe"] }
  ] },
  { title: "Goals", optional: true, fields: [
    { key: "comfortable_fitness_history", label: "How long has it been since you were comfortable with your level of fitness? How did you feel at that time?" },
    { key: "fitness_goals", label: "What are your fitness goals, and why?" },
    { key: "goal_timeline", label: "How long have you been thinking about achieving these goals?" },
    { key: "why_now", label: "What is motivating you to get started now? Do you have a timeframe for reaching your goals?" },
    { key: "goal_plan", label: "How many days a week were you thinking of training? How flexible is your diet?" },
    { key: "daily_nutrition", label: "What’s your daily nutrition like?" },
    { key: "fitness_apps", label: "Do you use fitness apps to keep track of your daily activities? If so, which apps?" },
    { key: "commitment_level", label: "On a scale from 1 to 5, how ready are you to make consistent changes to your training?", number: true },
    { key: "ready_for_change", label: "Are you ready for a change today?", choices: ["Yes", "No", "Maybe"] }
  ] },
  { title: "Lifestyle", optional: true, fields: [
    { key: "occupation", label: "What is your current occupation?" },
    { key: "repetitive_movements", label: "Does your occupation require extended periods of repetitive movements?" },
    { key: "work_stress", label: "Does your occupation cause you anxiety or mental stress?" },
    { key: "recreational_activities", label: "Do you partake in any recreational activities?" },
    { key: "hobbies", label: "Do you have any hobbies?" },
    { key: "pain_or_injuries", label: "Have you had pain or injuries in your ankles, knees, hips, back, shoulders, or elsewhere?" },
    { key: "surgeries", label: "Have you ever had any surgeries?" },
    { key: "sleep_schedule", label: "What time do you go to bed? What time do you wake up?" }
  ] },
  { title: "Training logistics", optional: true, fields: [
    { key: "home_equipment", label: "What workout equipment do you have at home?" },
    { key: "availability_days", label: "Preferred days for training", multiple: true, choices: [
      "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"
    ] },
    { key: "availability_times", label: "Preferred days and times for training" },
    { key: "additional_notes", label: "Anything else I should know about you?" }
  ] }
];
