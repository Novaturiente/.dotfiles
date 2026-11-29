CREATE DATABASE IF NOT EXISTS `lms-practice`;
-- all privileges on *.* so Prisma can create its shadow DB
GRANT ALL PRIVILEGES ON *.* TO 'dev'@'%' WITH GRANT OPTION;
FLUSH PRIVILEGES;
