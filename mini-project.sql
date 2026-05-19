CREATE DATABASE IF NOT EXISTS mini_social_network;
USE mini_social_network;

-- 1. Bảng Users
CREATE TABLE users (
    user_id INT AUTO_INCREMENT PRIMARY KEY,
    username VARCHAR(50) NOT NULL UNIQUE,
    password VARCHAR(255) NOT NULL,
    email VARCHAR(100) NOT NULL UNIQUE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- 2. Bảng Posts
CREATE TABLE posts (
    post_id INT AUTO_INCREMENT PRIMARY KEY,
    user_id INT NOT NULL,
    content TEXT,
    like_count INT DEFAULT 0,
    comment_count INT DEFAULT 0,
    FOREIGN KEY (user_id) REFERENCES users(user_id),
    FULLTEXT KEY idx_content (content) -- Cài đặt Full-Text Search cho cột content
);

-- 3. Bảng Comments
CREATE TABLE comments (
    comment_id INT AUTO_INCREMENT PRIMARY KEY,
    post_id INT NOT NULL,
    user_id INT NOT NULL,
    content TEXT NOT NULL,
    FOREIGN KEY (post_id) REFERENCES posts(post_id),
    FOREIGN KEY (user_id) REFERENCES users(user_id)
);

-- 4. Bảng Likes
CREATE TABLE likes (
    user_id INT NOT NULL,
    post_id INT NOT NULL,
    FOREIGN KEY (user_id) REFERENCES users(user_id),
    FOREIGN KEY (post_id) REFERENCES posts(post_id),
    CONSTRAINT uq_user_post UNIQUE (user_id, post_id) -- Đảm bảo mỗi người chỉ like 1 bài viết 1 lần
);

-- 5. Bảng Friends
CREATE TABLE friends (
    user_id INT NOT NULL,
    friend_id INT NOT NULL,
    PRIMARY KEY (user_id, friend_id),
    FOREIGN KEY (user_id) REFERENCES users(user_id),
    FOREIGN KEY (friend_id) REFERENCES users(user_id)
);

-- 6. Bảng Post Logs (Dành cho chức năng mở rộng)
CREATE TABLE post_logs (
    log_id INT AUTO_INCREMENT PRIMARY KEY,
    post_id INT NOT NULL,
    post_content TEXT,
    deleted_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- CHUẨN BỊ MOCK DATA (Ít nhất 3 users, 3 posts và tương tác cơ bản)
INSERT INTO users (username, password, email) VALUES
('thien_tran', 'hashed_pass_1', 'thien@gmail.com'),
('minh_anh', 'hashed_pass_2', 'minhanh@gmail.com'),
('hoang_nam', 'hashed_pass_3', 'namhoang@gmail.com');

INSERT INTO posts (user_id, content) VALUES
(1, 'Hôm nay trời đẹp quá, cùng học MySQL nào!'),
(2, 'Tìm đồng đội leo rank Đấu Trường Chân Lý đêm nay.'),
(3, 'Dự án phân hệ xử lý dữ liệu mạng xã hội thu nhỏ.');

CREATE OR REPLACE VIEW view_user_info AS
SELECT user_id, username, email, created_at
FROM users;

-- Test View:
-- SELECT * FROM view_user_info;

DELIMITER $$

CREATE PROCEDURE sp_add_user(
    IN p_username VARCHAR(50),
    IN p_password VARCHAR(255),
    IN p_email VARCHAR(100)
)
BEGIN
    -- Kiểm tra trùng lặp username hoặc email
    IF EXISTS (SELECT 1 FROM users WHERE username = p_username) THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Lỗi: Tên tài khoản (username) đã tồn tại!';
    ELSEIF EXISTS (SELECT 1 FROM users WHERE email = p_email) THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Lỗi: Địa chỉ Email đã được sử dụng!';
    ELSE
        -- Thực hiện thêm mới nếu hợp lệ
        INSERT INTO users (username, password, email)
        VALUES (p_username, p_password, p_email);
    END IF;
END $$

DELIMITER ;

DELIMITER $$

-- 1. Trigger tăng Like
CREATE TRIGGER tg_after_like_insert
AFTER INSERT ON likes
FOR EACH ROW
BEGIN
    UPDATE posts 
    SET like_count = like_count + 1
    WHERE post_id = NEW.post_id;
END $$

-- 2. Trigger giảm Like (Có check chặn dưới 0)
CREATE TRIGGER tg_after_like_delete
AFTER DELETE ON likes
FOR EACH ROW
BEGIN
    UPDATE posts 
    SET like_count = CASE WHEN like_count > 0 THEN like_count - 1 ELSE 0 END
    WHERE post_id = OLD.post_id;
END $$

-- 3. Trigger tăng Comment
CREATE TRIGGER tg_after_comment_insert
AFTER INSERT ON comments
FOR EACH ROW
BEGIN
    UPDATE posts 
    SET comment_count = comment_count + 1
    WHERE post_id = NEW.post_id;
END $$

-- 4. Trigger giảm Comment (Có check chặn dưới 0)
CREATE TRIGGER tg_after_comment_delete
AFTER DELETE ON comments
FOR EACH ROW
BEGIN
    UPDATE posts 
    SET comment_count = CASE WHEN comment_count > 0 THEN comment_count - 1 ELSE 0 END
    WHERE post_id = OLD.post_id;
END $$

DELIMITER ;

DELIMITER $$

CREATE PROCEDURE sp_user_activity_report()
BEGIN
    SELECT 
        u.user_id,
        u.username,
        COUNT(DISTINCT p.post_id) AS total_posts,
        COUNT(DISTINCT l.post_id) AS total_likes_given,
        COUNT(DISTINCT c.comment_id) AS total_comments_made
    FROM users u
    LEFT JOIN posts p ON u.user_id = p.user_id
    LEFT JOIN likes l ON u.user_id = l.user_id
    LEFT JOIN comments c ON u.user_id = c.user_id
    GROUP BY u.user_id, u.username;
END $$

DELIMITER ;

DELIMITER $$

CREATE PROCEDURE sp_delete_user(
    IN p_user_id INT
)
BEGIN
    -- Khai báo trình xử lý lỗi để ROLLBACK khi xảy ra bất kỳ lỗi SQL nào
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Giao dịch thất bại! Đã ROLLBACK toàn bộ thao tác xóa.';
    END;

    -- Bắt đầu Transaction giao dịch toàn vẹn
    START TRANSACTION;
        
        -- 1. Xóa dữ liệu ở bảng con 'likes' liên quan đến user (bao gồm cả lượt like của user và lượt like trên bài viết của user)
        DELETE FROM likes WHERE user_id = p_user_id OR post_id IN (SELECT post_id FROM posts WHERE user_id = p_user_id);
        
        -- 2. Xóa dữ liệu ở bảng con 'comments' (bình luận của user hoặc bình luận nằm trong bài viết của user)
        DELETE FROM comments WHERE user_id = p_user_id OR post_id IN (SELECT post_id FROM posts WHERE user_id = p_user_id);
        
        -- 3. Xóa mối quan hệ bạn bè của user này ở bảng 'friends'
        DELETE FROM friends WHERE user_id = p_user_id OR friend_id = p_user_id;
        
        -- 4. Xóa các bài viết của chính user đó ở bảng 'posts'
        DELETE FROM posts WHERE user_id = p_user_id;
        
        -- 5. Cuối cùng, xóa chính user đó ở bảng cha 'users'
        DELETE FROM users WHERE user_id = p_user_id;
        
    -- Nếu mọi lệnh thành công, xác nhận lưu thay đổi
    COMMIT;
END $$

DELIMITER ;

DELIMITER $$

CREATE TRIGGER tg_before_friend_insert
BEFORE INSERT ON friends
FOR EACH ROW
BEGIN
    -- Lỗi 1: Tự kết bạn với chính mình
    IF NEW.user_id = NEW.friend_id THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Lỗi: Bạn không thể tự kết bạn với chính mình!';
        
    -- Lỗi 2: Trùng lặp dữ liệu đã tồn tại
    ELSEIF EXISTS (SELECT 1 FROM friends WHERE user_id = NEW.user_id AND friend_id = NEW.friend_id) THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Lỗi: Mối quan hệ kết bạn này đã tồn tại!';
        
    -- Lỗi 3: Lời mời đảo chiều đã tồn tại (B đã gửi kết bạn cho A)
    ELSEIF EXISTS (SELECT 1 FROM friends WHERE user_id = NEW.friend_id AND friend_id = NEW.user_id) THEN
        SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'Lỗi: Hai người đã là bạn bè của nhau (đã có mối quan hệ đảo chiều)!';
    END IF;
END $$

DELIMITER ;

DELIMITER $$

CREATE TRIGGER tg_after_post_delete
AFTER DELETE ON posts
FOR EACH ROW
BEGIN
    INSERT INTO post_logs (post_id, post_content, deleted_at)
    VALUES (OLD.post_id, OLD.content, NOW());
END $$

DELIMITER ;