# 3.3 Thiết kế Module AI (Chi tiết)

Tài liệu này bổ sung các thông số kỹ thuật chi tiết cho Module AI, nhằm giải quyết các phần thông tin còn thiếu trong báo cáo nghiên cứu.

## 1. Model & Algorithm Specifics

### Embedding Model
*   **Model**: `sentence-transformers/all-MiniLM-L6-v2`
*   **Lý do lựa chọn**:
    *   Hiệu năng cao (Top tier trong các model kích thước nhỏ trên MTEB benchmark).
    *   Tốc độ inference cực nhanh (< 50ms trên CPU), phù hợp cho backend server không có GPU mạnh.
    *   Kích thước nhỏ (~80MB), dễ dàng containerize.
*   **Dimension**: 384 chiều.
*   **Language Support**: Tối ưu cho tiếng Anh.
    *   *Note*: Nếu hệ thống tập trung vào văn bản tiếng Việt, khuyến nghị chuyển sang `bkai-foundation-models/vietnamese-bi-encoder` hoặc `VoVanPhuc/sup-SimCSE-VietNamese-phobert-base`.

### LLM (Large Language Model)
*   **Primary Model**: `GPT-4o-mini` (qua OpenAI API).
    *   *Lý do*: Chi phí thấp hơn nhiều so với GPT-4, tốc độ nhanh, context window lớn (128k), đủ thông minh cho các tác vụ RAG và Parsing.
*   **Fallback/Local Option**: `Llama-3-8B-Instruct` (Quantized 4-bit).
    *   *Triển khai*: Sử dụng `Ollama` hoặc `vLLM` nếu yêu cầu bảo mật dữ liệu nội bộ (không gửi qua API).
*   **Vai trò**:
    *   **RAG Chatbot**: Tổng hợp câu trả lời từ documents.
    *   **Resume Parser**: Trích xuất thông tin phi cấu trúc từ CV (PDF/Docx) thành JSON.
    *   **Explanation**: Giải thích lý do tại sao hồ sơ phù hợp với học bổng.

### Resume Parser Algorithm
*   **Pipeline**:
    1.  **Text Extraction**: Sử dụng `PyMuPDF` (fitz) để trích xuất raw text từ PDF, giữ lại layout cơ bản.
    2.  **Cleaning**: Loại bỏ header, footer, ký tự lạ.
    3.  **Structure Extraction (LLM)**: Gửi raw text vào LLM với prompt yêu cầu output JSON theo schema định sẵn.
*   **Output Schema**:
    ```json
    {
      "personal_info": { ... },
      "education": [ { "degree": "...", "gpa": 3.5, ... } ],
      "skills": ["Python", "React", ...],
      "experience": [ ... ]
    }
    ```

### Matching Algorithm
*   **Core Approach**: Hybrid Matching (Kết hợp Semantic Search và Rule-based).
*   **Công thức tính điểm (Scoring Formula)**:
    ```python
    Final_Score = (Semantic_Similarity * W1) + (Skill_Overlap * W2) + (GPA_Fit * W3)
    ```
    *   `Semantic_Similarity`: Cosine Similarity giữa vector hồ sơ và vector yêu cầu học bổng (Model: all-MiniLM-L6-v2).
    *   `Skill_Overlap`: Tỉ lệ trùng khớp từ khóa kỹ năng (Jaccard Index).
    *   `GPA_Fit`: 1.0 nếu GPA >= Yêu cầu, giảm dần nếu thấp hơn.
*   **Trọng số (Weights)**:
    *   `W1 (Semantic)`: 0.5
    *   `W2 (Skills)`: 0.3
    *   `W3 (GPA/Hard Constraints)`: 0.2
*   **Thresholds**:
    *   `Score >= 0.85`: **Excellent Match** (Gợi ý ưu tiên, gắn nhãn "Phù hợp nhất").
    *   `Score >= 0.70`: **Good Match** (Gợi ý tiêu chuẩn).
    *   `Score < 0.60`: **Low Relevance** (Ẩn khỏi danh sách gợi ý chính).

## 2. FAISS Configuration

*   **Index Type**: `IndexFlatL2` (Exact Search).
    *   *Lý do*: Với Knowledge Base hiện tại (61 docs) và số lượng học bổng dự kiến < 100,000, việc tìm kiếm chính xác (Brute-force) vẫn đạt tốc độ < 10ms, không cần thiết phải dùng Approximate Nearest Neighbor (ANN) như IVF hay HNSW để đánh đổi độ chính xác.
*   **Dimension**: 384 (Khớp với output của `all-MiniLM-L6-v2`).
*   **Metric**: Euclidean Distance (L2).
    *   *Lưu ý*: Để tính Cosine Similarity, vectors cần được normalize (L2 normalization) trước khi add vào index.
*   **Cluster**: Không áp dụng (do dùng IndexFlatL2).

## 3. RAG Pipeline Details

*   **Document Chunking**:
    *   **Method**: `RecursiveCharacterTextSplitter` (LangChain).
    *   **Chunk Size**: 512 tokens.
    *   **Chunk Overlap**: 100 tokens (Đảm bảo ngữ cảnh không bị cắt giữa chừng).
*   **Retrieval**:
    *   **Top-K**: 5 chunks có điểm similarity cao nhất.
    *   **Re-ranking**: Không bắt buộc ở giai đoạn 1. Có thể thêm `Cross-Encoder` nếu độ chính xác retrieval thấp.
*   **Context Window**:
    *   **LLM Limit**: 128k tokens.
    *   **Prompt Context**: Giới hạn khoảng 3000 tokens (để tối ưu chi phí và tốc độ).
*   **Prompt Template**:
    ```text
    System: Bạn là chuyên gia tư vấn học bổng của ScholarHub. Hãy trả lời câu hỏi của người dùng dựa trên thông tin ngữ cảnh được cung cấp.
    Nếu thông tin không có trong ngữ cảnh, hãy trả lời trung thực là "Tôi không tìm thấy thông tin này".

    Context:
    {context}

    User Question:
    {question}

    Answer:
    ```

## 4. Performance Metrics (KPIs)

*   **Matching Accuracy**:
    *   Target: > 85% (Kiểm thử bằng tập dữ liệu vàng - Golden Dataset do chuyên gia đánh giá).
*   **Recommendation Hit Rate**:
    *   Target: > 70% (Người dùng click xem chi tiết 1 trong 5 học bổng đầu tiên).
*   **System Latency**:
    *   **Vector Search (FAISS)**: < 20ms.
    *   **Profile Matching (Full process)**: < 200ms/request.
    *   **Chatbot Response**: < 3s (Time to First Token).

## 5. Training & Evaluation

*   **Fine-tuning**:
    *   Hiện tại: **NO**. Sử dụng Pre-trained model.
    *   Tương lai: Nếu domain học bổng có nhiều từ chuyên ngành lạ, sẽ fine-tune model embedding bằng phương pháp **GPL (Generative Pseudo Labeling)**.
*   **Evaluation Framework**:
    *   Sử dụng **Ragas** để đánh giá RAG pipeline.
    *   Metrics:
        *   **Context Precision**: Tỉ lệ thông tin liên quan trong Top-K retrieved chunks.
        *   **Faithfulness**: Độ trung thực của câu trả lời so với context.
        *   **Answer Relevance**: Độ liên quan của câu trả lời với câu hỏi.
