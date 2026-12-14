from pathlib import Path
p=Path('calibration_output/prepare_pmt_fix.py');s=p.read_text(encoding='utf-8')
s=s.replace("s=s.replace('        replyPending = false;'", "s=s.replace(\"            obj.writeTrace('DEINIT','begin');\",\"            obj.resetCommunication();\\n            obj.writeTrace('DEINIT','begin');\",1)\ns=s.replace('        replyPending = false;'",1)
s=s.replace("        function communicationFault(obj,detail)\n            if", "        function communicationFault(obj,detail)\n            obj.resetCommunication();\n            obj.errorMsg=detail;\n            obj.writeTrace('COMM FAULT',detail);\n        end\n        function resetCommunication(obj)\n            if",1)
s=s.replace("            obj.errorMsg=detail;\n            obj.writeTrace('COMM FAULT',detail);\n        end\n        function finishSending", "            obj.sendingCommand=false;obj.processingReply=false;\n        end\n        function finishSending",1)
s=s.replace("'communicationFault','finishSending'","'communicationFault','resetCommunication','finishSending'")
p.write_bytes(s.encode('utf-8'))
